import 'dart:io';
import 'package:test/test.dart';
import '../setup.dart' as setup;
import 'helpers/scratch_temp.dart';

void main() {
  const desktop = ['windows', 'macos', 'linux'];
  test(
    'normal desktop builds always ship the agent; mobile builds never do',
    () {
      for (final platform in desktop) {
        expect(setup.includeAgent(platform), isTrue);
      }
      for (final platform in ['android', 'ios']) {
        expect(setup.includeAgent(platform), isFalse);
      }
    },
  );

  test(
    'ordinary desktop staging replaces stale helpers before signing',
    () async {
      final dir = scratchTempDir('agent-stage-');
      addTearDown(() => trashDir(dir));
      for (final platform in desktop) {
        final file = File(
          '${dir.path}/portalctl${platform == 'windows' ? '.exe' : ''}',
        );
        // An incremental build may already contain the previous executable.
        for (final arch in ['arm64', 'x64']) {
          await setup.stagePortalAgent(
            Directory.current.path,
            platform,
            arch,
            dir.absolute.path,
          );
          expect(
            setup.executableArchitecturesOf(await file.openRead(0, 512).first),
            {arch},
            reason: '$platform $arch',
          );
        }
      }
    },
    skip: Platform.environment['PORTAL_AGENT_INTEGRATION'] != '1',
  );
}
