import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows show requests a Flutter frame after visibility is forwarded', () {
    final runner = File('windows/runner/flutter_window.cpp').readAsStringSync();
    final handler = runner.substring(runner.indexOf('FlutterWindow::MessageHandler('));
    final visibility = handler.indexOf('WindowPluginForwardVisibility(');
    final show = handler.indexOf('message == WM_SHOWWINDOW && wparam == TRUE');
    final posted = handler.indexOf('PostMessageW(hwnd, kRedrawAfterShowMessage');
    final redraw = handler.indexOf('flutter_controller_->ForceRedraw()');

    expect(visibility, isNonNegative);
    expect(show, greaterThan(visibility));
    expect(posted, greaterThan(show));
    expect(redraw, greaterThan(posted));
    expect(
      handler.substring(posted, redraw),
      contains('message == kRedrawAfterShowMessage'),
      reason: 'Redraw after ShowWindow returns, not within WM_SHOWWINDOW',
    );
    expect(
      handler.substring(posted, redraw),
      contains('IsWindowVisible(hwnd)'),
      reason: 'A queued redraw must not wake a window hidden in the meantime',
    );
    expect(
      handler.substring(posted, redraw),
      contains('GetNativeWindow()'),
      reason: 'The Flutter child must be invalidated after its parent is shown',
    );
  });
}
