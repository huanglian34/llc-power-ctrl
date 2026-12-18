import 'dart:typed_data';

/// Abstract byte-stream transport for LLC power hardware (Serial, BLE, Mock).
abstract class PowerTransport {
  bool get isOpen;
  Future<void> write(List<int> data);
  Future<void> close();
}

typedef TransportRxCallback = void Function(Uint8List data);
typedef TransportLogCallback = void Function(String msg, [dynamic level]);
