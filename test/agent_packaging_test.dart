import 'dart:io';
import 'package:test/test.dart';
import '../setup.dart' as setup;
import 'helpers/scratch_temp.dart';

void main() {
  test('ordinary and mobile builds never enable the agent gateway', () {
    for (final platform in ['windows', 'macos', 'linux']) {
      expect(setup.includeAgent(platform, {}), isFalse);
      expect(setup.includeAgent(platform, {'PORTAL_AGENT_API': '1'}), isTrue);
    }
    expect(setup.includeAgent('android', {'PORTAL_AGENT_API': '1'}), isFalse);
  });
  test(
    'desktop preview staging produces the executable in the signed directory',
    () async {
      final dir = scratchTempDir('agent-stage-');
      addTearDown(() => trashDir(dir));
      for (final platform in ['windows', 'macos', 'linux']) {
        await setup.stagePortalAgent(
          Directory.current.path,
          platform,
          'x64',
          dir.absolute.path,
          true,
        );
        final file = File(
          '${dir.path}/portalctl${platform == 'windows' ? '.exe' : ''}',
        );
        expect(file.lengthSync(), greaterThan(0));
        await expectLater(
          setup.stagePortalAgent(
            Directory.current.path,
            platform,
            'x64',
            dir.absolute.path,
            false,
          ),
          throwsStateError,
        );
      }
    },
    skip: Platform.environment['PORTAL_AGENT_INTEGRATION'] != '1',
  );
}
