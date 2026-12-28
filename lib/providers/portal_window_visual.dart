import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Native window visibility and focus without any desktop plugin types.
///
/// Both fields start active so app startup is never held inactive before the
/// first native query or focus event arrives; the foreground app-lifecycle
/// gate is tracked separately and requires `resumed`.
typedef PortalWindowVisual = ({bool visible, bool focused});

/// True on desktop targets (macOS, Windows, Linux), read through
/// [defaultTargetPlatform] so widget tests can simulate a mobile platform.
bool get isDesktopTargetPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.macOS || TargetPlatform.windows || TargetPlatform.linux => true,
  _ => false,
};

class PortalWindowVisualNotifier extends Notifier<PortalWindowVisual> {
  @override
  PortalWindowVisual build() => (visible: true, focused: true);

  void setVisible(bool visible) {
    if (state.visible == visible) return;
    state = (visible: visible, focused: state.focused);
  }

  void setFocused(bool focused) {
    if (state.focused == focused) return;
    state = (visible: state.visible, focused: focused);
  }
}

final portalWindowVisualProvider =
    NotifierProvider<PortalWindowVisualNotifier, PortalWindowVisual>(
      PortalWindowVisualNotifier.new,
    );
