import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../models/power_models.dart';
import 'power_transport.dart';

// ======================== Win32 FFI Structs ========================

final class _Dcb extends Struct {
  @Uint32()
  external int dcbLength;
  @Uint32()
  external int baudRate;
  @Uint32()
  external int flags;
  @Uint16()
  external int wReserved;
  @Uint16()
  external int xonLim;
  @Uint16()
  external int xoffLim;
  @Uint8()
  external int byteSize;
  @Uint8()
  external int parity;
  @Uint8()
  external int stopBits;
  @Int8()
  external int xonChar;
  @Int8()
  external int xoffChar;
  @Int8()
  external int errorChar;
  @Int8()
  external int eofChar;
  @Int8()
  external int evtChar;
  @Uint16()
  external int wReserved1;
}

final class _CommTimeouts extends Struct {
  @Uint32()
  external int readIntervalTimeout;
  @Uint32()
  external int readTotalTimeoutMultiplier;
  @Uint32()
  external int readTotalTimeoutConstant;
  @Uint32()
  external int writeTotalTimeoutMultiplier;
  @Uint32()
  external int writeTotalTimeoutConstant;
}

// ======================== Kernel32 Bindings ========================

typedef _CreateFileWNative = IntPtr Function(
  Pointer<Utf16> lpFileName,
  Uint32 dwDesiredAccess,
  Uint32 dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  Uint32 dwCreationDisposition,
  Uint32 dwFlagsAndAttributes,
  IntPtr hTemplateFile,
);
typedef _CreateFileWDart = int Function(
  Pointer<Utf16> lpFileName,
  int dwDesiredAccess,
  int dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  int dwCreationDisposition,
  int dwFlagsAndAttributes,
  int hTemplateFile,
);

typedef _GetCommStateNative = Int32 Function(IntPtr hFile, Pointer<_Dcb> lpDcb);
typedef _GetCommStateDart = int Function(int hFile, Pointer<_Dcb> lpDcb);

typedef _SetCommStateNative = Int32 Function(IntPtr hFile, Pointer<_Dcb> lpDcb);
typedef _SetCommStateDart = int Function(int hFile, Pointer<_Dcb> lpDcb);

typedef _SetCommTimeoutsNative = Int32 Function(
    IntPtr hFile, Pointer<_CommTimeouts> lpCommTimeouts);
typedef _SetCommTimeoutsDart = int Function(
    int hFile, Pointer<_CommTimeouts> lpCommTimeouts);

typedef _PurgeCommNative = Int32 Function(IntPtr hFile, Uint32 dwFlags);
typedef _PurgeCommDart = int Function(int hFile, int dwFlags);

typedef _ReadFileNative = Int32 Function(
  IntPtr hFile,
  Pointer<Uint8> lpBuffer,
  Uint32 nNumberOfBytesToRead,
  Pointer<Uint32> lpNumberOfBytesRead,
  Pointer<Void> lpOverlapped,
);
typedef _ReadFileDart = int Function(
  int hFile,
  Pointer<Uint8> lpBuffer,
  int nNumberOfBytesToRead,
  Pointer<Uint32> lpNumberOfBytesRead,
  Pointer<Void> lpOverlapped,
);

typedef _WriteFileNative = Int32 Function(
  IntPtr hFile,
  Pointer<Uint8> lpBuffer,
  Uint32 nNumberOfBytesToWrite,
  Pointer<Uint32> lpNumberOfBytesWritten,
  Pointer<Void> lpOverlapped,
);
typedef _WriteFileDart = int Function(
  int hFile,
  Pointer<Uint8> lpBuffer,
  int nNumberOfBytesToWrite,
  Pointer<Uint32> lpNumberOfBytesWritten,
  Pointer<Void> lpOverlapped,
);

typedef _CloseHandleNative = Int32 Function(IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);

typedef _GetLastErrorNative = Uint32 Function();
typedef _GetLastErrorDart = int Function();

const int _genericRead = 0x80000000;
const int _genericWrite = 0x40000000;
const int _openExisting = 3;
const int _invalidHandleValue = -1;
const int _purgeRxClear = 0x0008;
const int _purgeTxClear = 0x0004;

// ======================== Public Transport Class ========================

class WinSerialTransport implements PowerTransport {
  Isolate? _isolate;
  ReceivePort? _rxPort;
  SendPort? _txPort;
  bool _isOpen = false;

  @override
  bool get isOpen => _isOpen;

  /// Lists available Windows COM ports via registry query.
  static Future<List<SerialPortItem>> listPorts() async {
    if (!Platform.isWindows) return const [];
    try {
      final result = await Process.run(
        'reg',
        ['query', r'HKLM\HARDWARE\DEVICEMAP\SERIALCOMM'],
        runInShell: false,
      );
      if (result.exitCode != 0) return const [];
      final lines = result.stdout.toString().split(RegExp(r'\r?\n'));
      final items = <SerialPortItem>[];
      final re = RegExp(r'^\s*(.+?)\s+REG_SZ\s+(COM\d+)\s*$', caseSensitive: false);
      for (final line in lines) {
        final m = re.firstMatch(line);
        if (m != null) {
          final descRaw = m.group(1)!.trim();
          final com = m.group(2)!.toUpperCase();
          final shortDesc = descRaw.contains(r'\')
              ? descRaw.split(r'\').last
              : descRaw;
          items.add(SerialPortItem(
            device: com,
            description: shortDesc,
            label: '$com - $shortDesc',
          ));
        }
      }
      items.sort((a, b) {
        final na = int.tryParse(a.device.replaceAll('COM', '')) ?? 0;
        final nb = int.tryParse(b.device.replaceAll('COM', '')) ?? 0;
        return na.compareTo(nb);
      });
      return items;
    } catch (_) {
      return const [];
    }
  }

  /// Opens a Windows COM port in a dedicated background isolate.
  Future<void> open({
    required String portName,
    int baudRate = 115200,
    required void Function(Uint8List data) onData,
    required void Function(String error) onError,
  }) async {
    if (!Platform.isWindows) {
      throw UnsupportedError('WinSerialTransport is only supported on Windows');
    }
    await close();

    final rxPort = ReceivePort();
    _rxPort = rxPort;
    final readyCompleter = Completer<SendPort>();

    rxPort.listen((msg) {
      if (msg is SendPort) {
        if (!readyCompleter.isCompleted) {
          readyCompleter.complete(msg);
        }
      } else if (msg is Map) {
        final type = msg['type'];
        if (type == 'opened') {
          _isOpen = true;
        } else if (type == 'open_err') {
          if (!readyCompleter.isCompleted) {
            readyCompleter.completeError(Exception(msg['err'].toString()));
          }
        } else if (type == 'rx') {
          final bytes = msg['data'] as Uint8List;
          onData(bytes);
        } else if (type == 'err') {
          _isOpen = false;
          onError(msg['err'].toString());
        }
      }
    });

    _isolate = await Isolate.spawn(
      _serialIsolateEntry,
      {
        'mainSend': rxPort.sendPort,
        'portName': portName,
        'baudRate': baudRate,
      },
    );

    try {
      _txPort = await readyCompleter.future
          .timeout(const Duration(seconds: 4));
      _isOpen = true;
    } catch (e) {
      await close();
      rethrow;
    }
  }

  @override
  Future<void> write(List<int> data) async {
    if (!_isOpen || _txPort == null) {
      throw Exception('串口未打开');
    }
    _txPort!.send({'cmd': 'tx', 'data': Uint8List.fromList(data)});
  }

  @override
  Future<void> close() async {
    _isOpen = false;
    final tx = _txPort;
    _txPort = null;
    if (tx != null) {
      try {
        tx.send({'cmd': 'close'});
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 60));
    }
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _rxPort?.close();
    _rxPort = null;
  }
}

// ======================== Worker Isolate ========================

void _serialIsolateEntry(Map<String, dynamic> args) {
  final mainSend = args['mainSend'] as SendPort;
  final portName = (args['portName'] as String).trim();
  final baudRate = args['baudRate'] as int;

  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final createFileW =
      kernel32.lookupFunction<_CreateFileWNative, _CreateFileWDart>(
          'CreateFileW');
  final getCommState =
      kernel32.lookupFunction<_GetCommStateNative, _GetCommStateDart>(
          'GetCommState');
  final setCommState =
      kernel32.lookupFunction<_SetCommStateNative, _SetCommStateDart>(
          'SetCommState');
  final setCommTimeouts =
      kernel32.lookupFunction<_SetCommTimeoutsNative, _SetCommTimeoutsDart>(
          'SetCommTimeouts');
  final purgeComm =
      kernel32.lookupFunction<_PurgeCommNative, _PurgeCommDart>('PurgeComm');
  final readFile =
      kernel32.lookupFunction<_ReadFileNative, _ReadFileDart>('ReadFile');
  final writeFile =
      kernel32.lookupFunction<_WriteFileNative, _WriteFileDart>('WriteFile');
  final closeHandle =
      kernel32.lookupFunction<_CloseHandleNative, _CloseHandleDart>(
          'CloseHandle');
  final getLastError =
      kernel32.lookupFunction<_GetLastErrorNative, _GetLastErrorDart>(
          'GetLastError');

  final fullPath = portName.startsWith(r'\\.\') ? portName : r'\\.\' + portName;
  final pathPtr = fullPath.toNativeUtf16();
  final handle = createFileW(
    pathPtr,
    _genericRead | _genericWrite,
    0,
    nullptr,
    _openExisting,
    0,
    0,
  );
  calloc.free(pathPtr);

  if (handle == _invalidHandleValue || handle == 0) {
    final err = getLastError();
    mainSend.send({'type': 'open_err', 'err': '无法打开串口 $portName (Win32 错误码 $err)'});
    return;
  }

  final dcb = calloc<_Dcb>();
  final timeouts = calloc<_CommTimeouts>();
  final rxBuf = calloc<Uint8>(256);
  final bytesReadPtr = calloc<Uint32>();
  final bytesWrittenPtr = calloc<Uint32>();

  try {
    dcb.ref.dcbLength = sizeOf<_Dcb>();
    if (getCommState(handle, dcb) == 0) {
      throw Exception('GetCommState 失败 (${getLastError()})');
    }
    dcb.ref.baudRate = baudRate;
    dcb.ref.byteSize = 8;
    dcb.ref.parity = 0; // NOPARITY
    dcb.ref.stopBits = 0; // ONESTOPBIT
    dcb.ref.flags = 0x0001; // fBinary = 1, no flow control
    if (setCommState(handle, dcb) == 0) {
      throw Exception('SetCommState 失败 (${getLastError()})');
    }

    timeouts.ref.readIntervalTimeout = 5;
    timeouts.ref.readTotalTimeoutMultiplier = 0;
    timeouts.ref.readTotalTimeoutConstant = 20;
    timeouts.ref.writeTotalTimeoutMultiplier = 0;
    timeouts.ref.writeTotalTimeoutConstant = 500;
    if (setCommTimeouts(handle, timeouts) == 0) {
      throw Exception('SetCommTimeouts 失败 (${getLastError()})');
    }

    purgeComm(handle, _purgeRxClear | _purgeTxClear);
  } catch (e) {
    closeHandle(handle);
    calloc.free(dcb);
    calloc.free(timeouts);
    calloc.free(rxBuf);
    calloc.free(bytesReadPtr);
    calloc.free(bytesWrittenPtr);
    mainSend.send({'type': 'open_err', 'err': e.toString()});
    return;
  }

  final cmdPort = ReceivePort();
  var running = true;

  cmdPort.listen((msg) {
    if (msg is! Map) return;
    final cmd = msg['cmd'];
    if (cmd == 'close') {
      running = false;
      cmdPort.close();
    } else if (cmd == 'tx' && running) {
      final data = msg['data'] as Uint8List;
      if (data.isEmpty) return;
      final txBuf = calloc<Uint8>(data.length);
      try {
        txBuf.asTypedList(data.length).setAll(0, data);
        writeFile(handle, txBuf, data.length, bytesWrittenPtr, nullptr);
      } finally {
        calloc.free(txBuf);
      }
    }
  });

  mainSend.send(cmdPort.sendPort);
  mainSend.send({'type': 'opened'});

  // Timer-driven polling loop so ReceivePort events (tx/close) interleave smoothly!
  Timer.periodic(const Duration(milliseconds: 10), (timer) {
    if (!running) {
      timer.cancel();
      closeHandle(handle);
      calloc.free(dcb);
      calloc.free(timeouts);
      calloc.free(rxBuf);
      calloc.free(bytesReadPtr);
      calloc.free(bytesWrittenPtr);
      return;
    }

    bytesReadPtr.value = 0;
    final ok = readFile(handle, rxBuf, 256, bytesReadPtr, nullptr);
    if (ok == 0) {
      final err = getLastError();
      running = false;
      timer.cancel();
      cmdPort.close();
      closeHandle(handle);
      calloc.free(dcb);
      calloc.free(timeouts);
      calloc.free(rxBuf);
      calloc.free(bytesReadPtr);
      calloc.free(bytesWrittenPtr);
      mainSend.send({'type': 'err', 'err': '串口读取异常 (Win32 错误码 $err)'});
      return;
    }
    final count = bytesReadPtr.value;
    if (count > 0) {
      final copy = Uint8List.fromList(rxBuf.asTypedList(count));
      mainSend.send({'type': 'rx', 'data': copy});
    }
  });
}
