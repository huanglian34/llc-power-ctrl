import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/protocol.dart';

class ParamsNotifier extends Notifier<Map<int, int>> {
  @override
  Map<int, int> build() {
    return Map<int, int>.unmodifiable({
      for (final p in kParams) p.id: p.defaultValue,
    });
  }

  void updateParam(int paramId, int value) {
    final next = Map<int, int>.from(state);
    next[paramId] = value;
    state = Map<int, int>.unmodifiable(next);
  }
}

final paramsProvider = NotifierProvider<ParamsNotifier, Map<int, int>>(
  ParamsNotifier.new,
);
