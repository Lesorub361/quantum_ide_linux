import 'package:flutter_test/flutter_test.dart';
import 'package:quantum_ide/core/utils/path_mapper.dart';
import 'package:quantum_ide/core/utils/platform_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Linux smoke tests', () {
    test('paths are native on Linux (no PRoot translation)', () {
      const projectPath = '/home/user/QuantumIDEProjects/my_app';
      expect(PathMapper.mapToGuest(projectPath, '/any/app/files/dir'), projectPath);
      expect(PathMapper.mapToHost(projectPath, '/any/app/files/dir'), projectPath);
      expect(PathMapper.mapToExternal(projectPath, '/any/app/files/dir'), projectPath);
    });

    test('default project directory is visible in the file manager', () {
      expect(PlatformUtils.defaultDesktopProjectsDir, endsWith('QuantumIDEProjects'));
      expect(PlatformUtils.isDesktop, isTrue);
      expect(PlatformUtils.defaultShell, isNotEmpty);
    });
  });
}
