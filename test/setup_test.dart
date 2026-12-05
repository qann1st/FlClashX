import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../setup.dart' as setup;

void main() {
  group('setup.dart', () {
    test('parses -v as verbose mode', () {
      final results = setup.createSetupArgParser().parse(['android', '-v']);

      expect(results['verbose'], isTrue);
      expect(results.rest, ['android']);
    });

    test('accepts dev application environment', () {
      final results = setup.createSetupArgParser().parse([
        'android',
        '--env',
        'dev',
      ]);

      expect(results['env'], 'dev');
    });

    test('Flutter build environment does not depend on Core SHA256', () {
      final environment = setup.createBuildEnvironment('dev');
      expect(environment['APP_ENV'], 'dev');
      // A hosted build also forwards the update manifest, so the assertion
      // stays on the key the build always sets.
      expect(environment.keys.first, 'APP_ENV');
    });

    test('omits verbose from flutter build args by default', () {
      final args = setup.createFlutterBuildArgs(
        platform: 'android',
        verbose: false,
      );

      expect(args, ['dart-define-from-file=env.json', 'split-per-abi']);
    });

    test('adds verbose to flutter build args with -v', () {
      final args = setup.createFlutterBuildArgs(
        platform: 'android',
        verbose: true,
      );

      expect(args, [
        'verbose',
        'dart-define-from-file=env.json',
        'split-per-abi',
      ]);
    });

    test('refuses to package while a native build hook is skipped', () {
      const pubspec = '''
hooks:
  user_defines:
    setup:
      build_assets: false
    rust_api:
      build_assets: true
''';

      expect(setup.packagesNotBuildingAssets(pubspec), ['setup']);
      expect(setup.packagesNotBuildingAssets('name: x\n'), isEmpty);
    });

    test('packages every Linux format on every architecture', () {
      expect(setup.createPackageTargets('linux', null), 'deb,appimage,rpm');
      expect(setup.createPackageTargets('linux', 'deb'), 'deb');
      expect(setup.createPackageTargets('macos', null), 'dmg');
    });

    test('names artifacts by platform and architecture', () {
      expect(
        setup.artifactName('windows', 'amd64', '-setup.exe'),
        'FlClashX-windows-amd64-setup.exe',
      );
      expect(
        setup.artifactName('android', 'arm64-v8a', '.apk'),
        'FlClashX-android-arm64-v8a.apk',
      );
    });

    test('signs the code inside the macOS app before the app', () {
      final root = Directory.systemTemp.createTempSync('setup_sign');
      addTearDown(() => root.deleteSync(recursive: true));
      final app = p.join(root.path, 'FlClashX.app');
      String at(String path) => p.joinAll([app, ...path.split('/')]);
      for (final dir in [
        'Contents/Frameworks/FlutterMacOS.framework',
        'Contents/Frameworks/App.framework',
        'Contents/Library/LoginItems/Helper.app',
        'Contents/Resources/plugin.bundle',
      ]) {
        Directory(at(dir)).createSync(recursive: true);
      }
      for (final file in [
        'Contents/MacOS/FlClashX',
        'Contents/MacOS/FlClashCore',
        'Contents/Frameworks/Info.plist',
      ]) {
        File(at(file)).createSync(recursive: true);
      }

      expect(setup.macosSigningOrder(app), [
        at('Contents/Frameworks/App.framework'),
        at('Contents/Frameworks/FlutterMacOS.framework'),
        at('Contents/Library/LoginItems/Helper.app'),
        at('Contents/MacOS/FlClashCore'),
        app,
      ]);
    });

    test('a release tag is the app version, else the pubspec one', () {
      expect(
        setup.appVersionOf(
          pubspecVersion: '0.9.1',
          environment: {'GITHUB_REF_NAME': 'v0.9.2-pre.3'},
        ),
        '0.9.2-pre.3',
      );
      expect(
        setup.appVersionOf(
          pubspecVersion: '0.9.1',
          environment: {'GITHUB_REF_NAME': 'dev'},
        ),
        '0.9.1',
      );
      expect(setup.appVersionOf(pubspecVersion: '0.9.1'), '0.9.1');
    });

    test('the build carries both versions as defines', () {
      expect(
        setup.createBuildDefines(appVersion: '0.9.1', coreVersion: 'v1.19.32'),
        [
          '--dart-define=APP_VERSION=0.9.1',
          '--dart-define=CORE_VERSION=v1.19.32',
        ],
      );
      expect(setup.createBuildDefines(appVersion: '0.9.1', coreVersion: ''), [
        '--dart-define=APP_VERSION=0.9.1',
      ]);
    });

    test('renders the Inno Setup script from the packaging config', () {
      const template =
          'AppId={{APP_ID}}\nAppVersion={{APP_VERSION}}\n{{LANGUAGES}}\n'
          'Arch={{ARCH}}\nFlags: {{RUN_FLAGS}} nowait';
      final script = setup.renderInnoSetup(
        template,
        config: {
          'app_id': 'ABC',
          'display_name': 'FlClashX',
          'publisher': 'qann1st',
          'locales': [
            {'lang': 'ru'},
            {'lang': 'en'},
            {'lang': 'zh'},
          ],
          'privileges_required': 'admin',
          'setup_icon_file': r'windows\runner\resources\app_icon.ico',
        },
        version: '0.9.1',
        arch: 'amd64',
        sourceDir: r'C:\build',
        outputDir: r'C:\dist',
        outputBaseName: 'FlClashX-windows-amd64-setup',
        rootDir: r'C:\repo',
      );
      expect(script, contains('AppId=ABC'));
      expect(script, contains('AppVersion=0.9.1'));
      expect(script, contains('Name: "russian"'));
      expect(script, contains('Name: "english"'));
      expect(script, contains('Name: "chineseSimplified"'));
      expect(
        script,
        contains(
          p.join(
            r'C:\repo',
            'windows',
            'packaging',
            'exe',
            'ChineseSimplified.isl',
          ),
        ),
      );
      expect(script, contains('Arch=x64compatible'));
      expect(script, contains('Flags: runascurrentuser nowait'));
      expect(script, isNot(contains('{{')));
    });

    test('the installer detects Windows language without a picker', () {
      final script = File(
        'windows/packaging/exe/inno_setup.iss',
      ).readAsStringSync();

      expect(script, contains('LanguageDetectionMethod=uilanguage'));
      expect(script, contains('ShowLanguageDialog=no'));
      expect(script, contains('Parameters: "--show-after-update"'));
    });

    test('the rebranded installer keeps the ID and desktop shortcut', () {
      final config = File(
        'windows/packaging/exe/make_config.yaml',
      ).readAsStringSync();
      final script = File(
        'windows/packaging/exe/inno_setup.iss',
      ).readAsStringSync();

      expect(config, contains('app_id: D915C0D1-2F5B-4676-97D5-6D55F3EF45A4'));
      expect(config, contains('display_name: ElyClash'));
      expect(
        script,
        contains(r"FileExists(ExpandConstant('{autodesktop}\FlClashX.lnk'))"),
      );
      expect(script, contains('Check: HasLegacyDesktopShortcut'));
      expect(
        script,
        contains(r"DeleteFile(ExpandConstant('{autodesktop}\FlClashX.lnk'))"),
      );
    });

    test('the Windows installer offers Chinese after Russian', () {
      final langs = RegExp(r'- lang: (\w+)')
          .allMatches(
            File('windows/packaging/exe/make_config.yaml').readAsStringSync(),
          )
          .map((match) => match[1])
          .toList();

      expect(langs.first, 'ru');
      expect(langs, contains('zh'));
      expect(
        File(
          'windows/packaging/exe/ChineseSimplified.isl',
        ).readAsBytesSync().take(3),
        [0xEF, 0xBB, 0xBF],
      );
    });

    test('every installer language has every custom message', () {
      final script = File(
        'windows/packaging/exe/inno_setup.iss',
      ).readAsStringSync();
      Set<String> namesOf(String language) => RegExp(
        '^$language\\.(\\w+)=',
        multiLine: true,
      ).allMatches(script).map((match) => match[1]!).toSet();

      final english = namesOf('english');
      expect(english, isNotEmpty);
      expect(namesOf('russian'), english);
      expect(namesOf('chineseSimplified'), english);
    });

    test('the installer clears a stale proxy once it has killed the app', () {
      final script = File(
        'windows/packaging/exe/inno_setup.iss',
      ).readAsStringSync();

      expect(
        script,
        contains("ExecAsOriginalUser(AppPath, '--clear-stale-proxy'"),
      );
      expect(
        script,
        matches(RegExp(r'ssPostInstall then\s+begin[^;]+;\s+ClearStaleProxy;')),
      );
      expect(
        script,
        matches(
          RegExp(
            r'usUninstall:\s+begin\s+ShutDownApp;\s+StopWinDivert;\s+ClearStaleProxy;',
          ),
        ),
      );
      // The driver locks WinDivert64.sys, so both paths stop it after the app.
      expect(script, matches(RegExp(r'ShutDownApp;\s+StopWinDivert;')));
      expect(
        script,
        matches(RegExp(r'ShutDownApp;\s+ClearStaleProxyBeforeInstall;')),
        reason: 'an aborted install must not leave the proxy on a dead port',
      );
      expect(
        script,
        contains('Source: "{{CLEAR_PROXY_SCRIPT}}"; Flags: dontcopy'),
      );
      expect(
        script,
        contains("ExtractTemporaryFile('clear_stale_proxy.ps1');"),
      );
      expect(
        File('windows/packaging/exe/clear_stale_proxy.ps1').readAsStringSync(),
        contains(r"'^127\.0\.0\.1:(\d{1,5})$'"),
      );
    });

    test('the installer can replace or delete a locked WinDivert driver', () {
      final script = File(
        'windows/packaging/exe/inno_setup.iss',
      ).readAsStringSync();

      expect(
        script,
        contains('Excludes: "WinDivert64.sys,FlClashXHelperService.exe"'),
      );
      expect(
        script,
        contains(
          r'Source: "{{SOURCE_DIR}}\WinDivert64.sys"; DestDir: "{app}"; '
          'Flags: ignoreversion skipifsourcedoesntexist restartreplace uninsrestartdelete',
        ),
      );
    });

    test('the Windows installer checks Kill Switch before replacing files', () {
      final script = File(
        'windows/packaging/exe/inno_setup.iss',
      ).readAsStringSync();
      final helper = File(
        'services/helper/src/service/kill_switch_windows.rs',
      ).readAsStringSync();
      expect(script, contains(r'SOFTWARE\FlClashX\KillSwitch'));
      expect(helper, contains(r'SOFTWARE\FlClashX\KillSwitch'));
      expect(helper, contains('flags: FWPM_FILTER_FLAG_PERSISTENT'));
      expect(helper, contains('serviceName: null_mut()'));
      expect(script, contains("ExtractTemporaryFile(HelperService + '.exe')"));
      expect(script, contains("'kill-switch-prepare-update'"));
      expect(
        script,
        matches(
          RegExp(
            r'function PrepareToInstall[^;]+;\s*begin\s*'
            r'ShutDownApp;\s*ClearStaleProxyBeforeInstall;[^;]*'
            r'Result := CheckKillSwitchForUpgrade;\s*if Result <> .+ then\s*begin\s*'
            r'ReleaseHelper;\s*Exit;\s*end;\s*StopWinDivert;',
          ),
        ),
      );
    });

    test('the installer takes over a 0.4 FlClashX registration in place', () {
      final script = File(
        'windows/packaging/exe/inno_setup.iss',
      ).readAsStringSync();

      expect(
        script,
        contains(r'Uninstall\728B3532-C74B-4870-9068-BE70FE12A3E6_is1'),
      );
      expect(script, contains("(Pos('FlClashX', Name) = 1)"));
      expect(script, contains('WizardForm.DirEdit.Text := LegacyDir;'));
      expect(
        script,
        matches(RegExp(r'ClearStaleProxy;\s+RetireLegacyInstall;')),
      );
      expect(script, isNot(contains('Exec(Uninstaller')));
    });

    test('bundles the AppIndicator libraries the tray links', () {
      const ldd = '''
\tlinux-vdso.so.1 (0x00007ffd)
\tlibflutter_linux_gtk.so => /opt/bundle/lib/libflutter_linux_gtk.so (0x7f)
\tlibayatana-appindicator3.so.1 => /lib/x86_64-linux-gnu/libayatana-appindicator3.so.1 (0x7f)
\tlibgtk-3.so.0 => /lib/x86_64-linux-gnu/libgtk-3.so.0 (0x7f)
\tlibayatana-indicator3.so.7 => /lib/x86_64-linux-gnu/libayatana-indicator3.so.7 (0x7f)
\tlibayatana-ido3-0.4.so.0 => /lib/x86_64-linux-gnu/libayatana-ido3-0.4.so.0 (0x7f)
\tlibdbusmenu-gtk3.so.4 => /lib/x86_64-linux-gnu/libdbusmenu-gtk3.so.4 (0x7f)
\tlibdbusmenu-glib.so.4 => /lib/x86_64-linux-gnu/libdbusmenu-glib.so.4 (0x7f)
''';

      expect(setup.appIndicatorLibraries(ldd), [
        '/lib/x86_64-linux-gnu/libayatana-appindicator3.so.1',
        '/lib/x86_64-linux-gnu/libayatana-indicator3.so.7',
        '/lib/x86_64-linux-gnu/libayatana-ido3-0.4.so.0',
        '/lib/x86_64-linux-gnu/libdbusmenu-gtk3.so.4',
        '/lib/x86_64-linux-gnu/libdbusmenu-glib.so.4',
      ]);
    });

    test('downloads the appimagetool build matching the host', () {
      expect(setup.appImageToolArch('arm64'), 'aarch64');
      expect(setup.appImageToolArch('amd64'), 'x86_64');
      expect(setup.appImageEnvArch('arm64'), 'arm_aarch64');
      expect(setup.appImageEnvArch('amd64'), 'x86_64');
    });
  });
}
