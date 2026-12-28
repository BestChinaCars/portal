import 'dart:async';

import 'package:fl_clash/common/pairing_transport.dart';
import 'package:fl_clash/common/subscription_pairing.dart';

class FakeSession implements PairingSession {
  @override
  final invitation = PairingInvitation(
    host: '192.168.1.20',
    port: 12345,
    token: 'abcdefghijklmnopqrstuvwxyz012345',
    expires: DateTime.now().add(const Duration(minutes: 5)),
  );
  final done = Completer<bool>();
  bool closed = false;
  @override
  Future<bool> get completed => done.future;
  @override
  Future<void> close() async {
    closed = true;
    if (!done.isCompleted) done.complete(false);
  }
}

class FakeTransport implements PairingTransport {
  FakeSession? session;
  PairingImport? import;
  final sent = <List<String>>[];
  @override
  Future<PairingSession?> receive(PairingImport import) async {
    this.import = import;
    return session = FakeSession();
  }

  @override
  Future<bool> send(PairingInvitation invitation, List<String> links) async {
    sent.add(links);
    return true;
  }
}
