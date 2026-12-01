import 'dart:io';

import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef DuoVerticalBar = ({
  bool left,
  double width,
  double top,
  double bottom,
});

abstract final class IOSDuoLayout {
  static const _channel = MethodChannel('com.piliplus.badapple/vertical-bar');
  static final _verticalBar = ValueNotifier<DuoVerticalBar?>(null);
  static ValueListenable<DuoVerticalBar?> get verticalBar => _verticalBar;
  static bool _observing = false;

  static Future<void> observe() async {
    if (!Platform.isIOS || _observing) return;
    _observing = true;
    bool receivedUpdate = false;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') {
        receivedUpdate = true;
        _update(call.arguments as List<Object?>?);
      }
    });
    try {
      final geometry = await _channel.invokeListMethod<num>('getGeometry');
      if (!receivedUpdate) _update(geometry);
    } on MissingPluginException {
      // Other iOS embedders can omit this channel.
    }
  }

  static void _update(List<Object?>? values) {
    final scale = Pref.uiScale;
    _verticalBar.value = switch (values) {
      [num left, num width, num top, num bottom] => (
        left: left == 1,
        width: width / scale,
        top: top / scale,
        bottom: bottom / scale,
      ),
      _ => null,
    };
  }

  static Future<void> setVideoVisible(int route, bool visible) async {
    if (!Platform.isIOS) return;
    try {
      await _channel.invokeMethod<void>('setVideoVisible', [route, visible]);
    } on MissingPluginException {
      // Other iOS embedders can omit this channel.
    }
  }
}
