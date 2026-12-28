import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dart:typed_data';

class TestAgentProcess implements Process {
  TestAgentProcess({this.result = 0});
  final commands = <Map<String, dynamic>>[];
  void emit(Map<String, dynamic> event) =>
      output.add(utf8.encode('${jsonEncode(event)}\n'));
  final int result;
  final output = StreamController<Uint8List>();
  bool killed = false;
  @override
  late final stdin = IOSink(
    StreamController<List<int>>()
      ..stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) => commands.add(jsonDecode(line) as Map<String, dynamic>),
          ),
  );
  @override
  Stream<Uint8List> get stdout => output.stream;
  @override
  Stream<Uint8List> get stderr => const Stream.empty();
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    unawaited(stdin.close());
    unawaited(output.close());
    return true;
  }

  @override
  int get pid => throw UnimplementedError();
  @override
  Future<int> get exitCode async => result;
}
