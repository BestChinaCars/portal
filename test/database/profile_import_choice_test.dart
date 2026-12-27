import 'package:drift/native.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('selected service rules survive a database restart', () async {
    final database = Database(NativeDatabase.memory());
    addTearDown(database.close);
    final profile = Profile.normal(
      url: 'https://example.invalid/sub',
    ).copyWith(importedServiceGroups: ['Video'], convertXrayToNetwork: true);
    await database.profilesDao.putAll([profile.toCompanion()]);
    final restored = await database.profilesDao.get(profile.id);
    expect(restored?.importedServiceGroups, ['Video']);
    expect(restored?.convertXrayToNetwork, isTrue);
  });
}
