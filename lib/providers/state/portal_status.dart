part of '../state.dart';

/// The desktop runtime derives Active from an optimistic session clock. On
/// Android the clock can also lead (or lag) the coordinator. Never show live
/// counters during a transition, a refusal or a Wi-Fi suspension.
enum PortalPowerPhase { off, starting, connected, stopping, failed, suspended }

/// Start and stop can outlive the dashboard (or finish out of order). This
/// is feedback only: it never changes the run intent, service or session clock.
class PortalRunFeedback extends Notifier<PortalPowerPhase?> {
  int _serial = 0;

  @override
  PortalPowerPhase? build() {
    // A native tile can start a new session without calling setRunning.
    ref.listen(isStartProvider, (_, _) {
      if (state == PortalPowerPhase.failed) state = null;
    });
    return null;
  }

  Future<bool> track(bool running, Future<bool> Function() command) async {
    final serial = ++_serial;
    state = running ? PortalPowerPhase.starting : PortalPowerPhase.stopping;
    var accepted = false;
    try {
      accepted = await command();
      return accepted;
    } finally {
      if (ref.mounted && serial == _serial) {
        state = accepted ? null : PortalPowerPhase.failed;
      }
    }
  }
}

final portalRunFeedbackProvider =
    NotifierProvider<PortalRunFeedback, PortalPowerPhase?>(
      PortalRunFeedback.new,
    );

final portalPowerPhaseProvider = Provider.autoDispose<PortalPowerPhase>((ref) {
  final feedback = ref.watch(portalRunFeedbackProvider);
  if (feedback != null && feedback != PortalPowerPhase.failed) return feedback;
  final status = ref.watch(portalStatusProvider);
  final running = ref.watch(isStartProvider);
  if (status.failed) return PortalPowerPhase.failed;
  if (status.busy) {
    return status.phase == 'Starting'
        ? PortalPowerPhase.starting
        : PortalPowerPhase.stopping;
  }
  if (feedback == PortalPowerPhase.failed) return PortalPowerPhase.failed;
  if (running && ref.watch(suspendProvider)) return PortalPowerPhase.suspended;
  // The desktop mirror may still have the previous clock value until the
  // next frame. Only Android has a separate owner to acknowledge the run.
  if (!running) return PortalPowerPhase.off;
  if (system.isAndroid && (!status.active || status.owner == null)) {
    return PortalPowerPhase.off;
  }
  return PortalPowerPhase.connected;
});

/// The portal's own record, as a provider: which core holds the tunnel, right now.
///
/// The list has to know that before it shows a core's rows: a group stays in memory after its
/// core stopped, and a list that draws it anyway is showing the previous owner's servers under
/// the current mode's heading. Only `Active` with the matching owner is a live answer.
class PortalStatusNotifier extends Notifier<PortalRuntimeStatus> {
  @override
  PortalRuntimeStatus build() {
    final source = portalRuntime.status;
    // Only a record that was Active and then lost its owner means a dead tunnel. On the way up
    // the same record is Off for a moment before the core answers, and treating that as a loss
    // cleared the clock seconds after the owner pressed connect — which read as "the button does
    // nothing", and on a desktop the engine was torn down with the clock.
    var sawActive = false;

    void onChange() {
      final next = source.value;
      state = next;
      if (next.phase == 'Active' && next.owner != null) sawActive = true;
      // A tunnel that died is not a tunnel. The native record is the one that knows — the
      // engine can stop under a screen that was never told — and this side's clock is what
      // `isStart` reads, so the clock is cleared here. Without it the portal keeps a running
      // timer over a connection that is gone.
      if (sawActive &&
          next.phase == 'Off' &&
          next.owner == null &&
          ref.read(runTimeProvider) != null &&
          !ref.read(suspendProvider)) {
        sawActive = false;
        ref.read(runTimeProvider.notifier).value = null;
      }
    }
    source.addListener(onChange);
    ref.onDispose(() => source.removeListener(onChange));
    if (system.isAndroid) return source.value;
    // A desktop has no native coordinator writing that record: the same question is answered
    // from what this side runs. Same rule as on the phone — only the owner's own live answer
    // fills the list — and the same shape, so nothing downstream needs a second code path.
    // A paused consumer resuming during build flushes isStartProvider; its
    // listener must not write this provider's state inside that build phase.
    void follow() {
      final next = _desktopStatus();
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        scheduleMicrotask(() {
          if (ref.mounted) state = _desktopStatus();
        });
      } else {
        state = next;
      }
    }
    ref.listen(isStartProvider, (_, _) => follow());
    ref.listen(patchClashConfigProvider.select((s) => s.mode), (_, _) => follow());
    return _desktopStatus();
  }

  /// What a desktop is running, in the shape the Android coordinator publishes.
  PortalRuntimeStatus _desktopStatus() {
    if (!ref.read(isStartProvider)) {
      return const PortalRuntimeStatus.unknown();
    }
    final simple =
        ref.read(patchClashConfigProvider.select((s) => s.mode)) == Mode.global;
    return PortalRuntimeStatus(
      generation: 1,
      phase: 'Active',
      owner: simple ? PortalOwner.xray : PortalOwner.mihomo,
      fdEpoch: 0,
      reason: '',
      engine: !simple,
      child: simple,
      childLine: '',
    );
  }
}

final portalStatusProvider =
    NotifierProvider<PortalStatusNotifier, PortalRuntimeStatus>(
        PortalStatusNotifier.new);

