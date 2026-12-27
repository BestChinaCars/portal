import 'dart:async';

typedef ExitStep = Future<void> Function();

final class SystemExitCoordinator {
  final Duration watchdogDuration;
  final ExitStep closeWindow;
  final ExitStep closeCore;
  final ExitStep stopHelperService;
  final ExitStep exitApplication;

  Future<void>? _operation;
  Future<void>? _helperStopOperation;
  Future<void>? _applicationExitOperation;

  SystemExitCoordinator({
    required this.watchdogDuration,
    required this.closeWindow,
    required this.closeCore,
    this.stopHelperService = _noOp,
    required this.exitApplication,
  });

  static Future<void> _noOp() async {}

  Future<void> exit({required ExitStep cleanup}) {
    final activeOperation = _operation;
    if (activeOperation != null) {
      return activeOperation;
    }
    final operation = _run(cleanup);
    _operation = operation;
    return operation;
  }

  Future<void> _run(ExitStep cleanup) async {
    Object? firstError;
    StackTrace? firstStackTrace;

    Future<void> runStep(ExitStep step) async {
      try {
        await step();
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }

    final watchdog = Timer(watchdogDuration, () {
      unawaited(_stopHelperAndExit().catchError((_) {}));
    });
    try {
      await runStep(cleanup);
      await runStep(closeWindow);
      await runStep(closeCore);
      await runStep(_stopHelperServiceOnce);
    } finally {
      watchdog.cancel();
      await runStep(_exitApplicationOnce);
    }
    final error = firstError;
    if (error != null) {
      Error.throwWithStackTrace(error, firstStackTrace!);
    }
  }

  Future<void> _stopHelperAndExit() async {
    try {
      await _stopHelperServiceOnce();
    } catch (_) {
      // A broken Helper must not prevent the watchdog from exiting the app.
    }
    await _exitApplicationOnce();
  }

  Future<void> _stopHelperServiceOnce() {
    final activeOperation = _helperStopOperation;
    if (activeOperation != null) return activeOperation;
    final operation = Future<void>.sync(stopHelperService);
    _helperStopOperation = operation;
    return operation;
  }

  Future<void> _exitApplicationOnce() {
    final activeOperation = _applicationExitOperation;
    if (activeOperation != null) {
      return activeOperation;
    }
    final operation = Future<void>.sync(exitApplication);
    _applicationExitOperation = operation;
    return operation;
  }
}
