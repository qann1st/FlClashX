import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/context_menu.dart';
import 'package:fl_clash/ui/frosted_surface.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/views/config/kill_switch.dart';
import 'package:fl_clash/views/proxies/setting.dart';
import 'package:fl_clash/views/theme.dart';
import 'package:fl_clash/widgets/managed_setting.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

/// Off the global Core, whose transport another file in a bundle may leave open.
class _NoProfileBaseCore extends Mock implements CoreHandlerInterface {
  @override
  Future<ProfileBase> getProfileBase(String path) =>
      Future.error(StateError('no Core in this test'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  Override noCore() => coreHandlerProvider.overrideWithValue(
    CoreController.scoped(_NoProfileBaseCore()),
  );

  const profile = Profile(
    id: 1,
    label: 'Plan',
    type: ProfileType.url,
    autoUpdateDuration: Duration.zero,
    providerHeaders: {'flclashx-settings': 'autoupdate'},
  );

  Future<void> pumpGeneral(
    WidgetTester tester, [
    Profile activeProfile = profile,
  ]) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([activeProfile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => activeProfile.id),
        noCore(),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.listen(appSettingProvider, (_, _) {});
    container.listen(profileHeadersActionProvider, (_, _) {});
    container
        .read(viewSizeProvider.notifier)
        .update((_) => const Size(1000, 3000));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: GeneralView()),
      ),
    );
    await tester.pumpAndSettle();
  }

  AppSettingProps setting() => container.read(appSettingProvider);

  Finder row() => find.widgetWithText(ListTile, 'Auto check for updates');

  testWidgets('Kill Switch has space below the updates card', (tester) async {
    await pumpGeneral(tester);
    final killSwitch = find.byType(KillSwitchItem);
    expect(
      tester.getTopLeft(killSwitch).dy,
      greaterThan(tester.getBottomLeft(row()).dy),
    );
  }, skip: safeModeBuild || !(system.hasHelperService || system.isMacOS));

  testWidgets('simple mode groups Kill Switch with startup settings', (
    tester,
  ) async {
    await pumpGeneral(
      tester,
      profile.copyWith(providerHeaders: {'flclashx-special': 'simple'}),
    );
    final startupCard = find
        .ancestor(
          of: find.widgetWithText(ListTile, 'Auto run'),
          matching: find.byType(FrostedGroup),
        )
        .first;
    expect(
      find.descendant(of: startupCard, matching: find.byType(KillSwitchItem)),
      findsOneWidget,
    );
  }, skip: safeModeBuild || !(system.hasHelperService || system.isMacOS));

  testWidgets('a managed row is dimmed and asks before it is taken over', (
    tester,
  ) async {
    await pumpGeneral(tester);
    expect(setting().autoCheckUpdate, isTrue);
    expect(
      find.ancestor(of: row(), matching: find.byType(Opacity)),
      findsOneWidget,
    );

    await tester.tap(row());
    await tester.pumpAndSettle();
    expect(find.text('Managed by your provider'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(setting().autoCheckUpdate, isTrue);
    expect(setting().ownedSettings, isEmpty);

    await tester.tap(row());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();

    expect(setting().ownedSettings, {'app.autoCheckUpdate'});
    expect(setting().autoCheckUpdate, isFalse);
    expect(
      find.ancestor(of: row(), matching: find.byType(Opacity)),
      findsNothing,
    );
  });

  testWidgets('Enter on a locked row asks before a takeover', (tester) async {
    await pumpGeneral(tester);
    final detector = find
        .ancestor(of: row(), matching: find.byType(FocusableActionDetector))
        .first;
    final inside = find
        .descendant(of: detector, matching: find.byType(GestureDetector))
        .first;
    Focus.of(tester.element(inside)).requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text('Managed by your provider'), findsOneWidget);
    expect(setting().autoCheckUpdate, isTrue);
    expect(setting().ownedSettings, isEmpty);
  });

  testWidgets('a locked row takes focus itself, never its control', (
    tester,
  ) async {
    await pumpGeneral(tester);
    final nodes = <FocusNode>[];
    void collect(Element element) {
      if (element.widget is Focus) {
        element.visitChildren((child) => nodes.add(Focus.of(child)));
      }
      element.visitChildren(collect);
    }

    tester.element(row()).visitChildren(collect);
    expect(nodes, isNotEmpty);
    expect(nodes.where((node) => node.canRequestFocus), isEmpty);

    final detector = find
        .ancestor(of: row(), matching: find.byType(FocusableActionDetector))
        .first;
    final inside = find
        .descendant(of: detector, matching: find.byType(GestureDetector))
        .first;
    expect(Focus.of(tester.element(inside)).canRequestFocus, isTrue);
  });

  testWidgets('a taken-over row is handed back from its context menu', (
    tester,
  ) async {
    await pumpGeneral(tester);
    container
        .read(appSettingProvider.notifier)
        .update(
          (state) => state.copyWith(
            ownedSettings: {'app.autoCheckUpdate'},
            autoCheckUpdate: false,
          ),
        );
    await tester.pumpAndSettle();

    await tester.tap(row(), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hand back to provider'));
    await tester.pumpAndSettle();

    expect(setting().ownedSettings, isEmpty);
    expect(setting().autoCheckUpdate, isTrue);
  });

  testWidgets('one row in diagnostics hands every setting back', (
    tester,
  ) async {
    await pumpGeneral(tester);
    container
        .read(appSettingProvider.notifier)
        .update(
          (state) => state.copyWith(
            ownedSettings: {'app.autoCheckUpdate', 'clash.allow-lan'},
            autoCheckUpdate: false,
          ),
        );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Hand settings back to provider'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Hand settings back to provider'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(setting().ownedSettings, isEmpty);
    expect(setting().autoCheckUpdate, isTrue);
  });

  Future<void> pumpTheme(WidgetTester tester, String view) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final styled = Profile(
      id: 2,
      label: 'Plan',
      type: ProfileType.url,
      autoUpdateDuration: Duration.zero,
      providerHeaders: {'flclashx-view': view},
    );
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([styled])),
        currentProfileIdProvider.overrideWithBuild((_, _) => styled.id),
        noCore(),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container
        .read(viewSizeProvider.notifier)
        .update((_) => const Size(1000, 3000));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ThemeView()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the theme key dims the appearance block', (tester) async {
    await pumpTheme(tester, 'app.theme:dark');

    expect(
      find.ancestor(
        of: find.text('Appearance'),
        matching: find.byType(Opacity),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.text('Theme mode'),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );
  });

  testWidgets('the hint shows only on a page with a managed row', (
    tester,
  ) async {
    await pumpGeneral(tester);
    expect(
      find.text(
        'Dimmed settings with a closed lock are set by your subscription. '
        'Tap one to change it yourself.',
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ProxiesSetting()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ManagedSettingsHint), findsOneWidget);
    expect(find.textContaining('Dimmed settings'), findsNothing);
  });

  Finder lock({required bool locked}) => find.byWidgetPredicate(
    (widget) => widget is SettingLock && widget.locked == locked,
  );

  testWidgets('simple mode and its log level can be taken over separately', (
    tester,
  ) async {
    await pumpGeneral(
      tester,
      profile.copyWith(providerHeaders: {'flclashx-special': 'simple'}),
    );
    final mode = find.widgetWithText(ListTile, 'Simple mode');
    final level = find.widgetWithText(ListTile, 'Log level');
    expect(
      find.descendant(of: mode, matching: lock(locked: true)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: level, matching: lock(locked: true)),
      findsOneWidget,
    );

    await tester.tapAt(tester.getCenter(mode));
    await tester.pumpAndSettle();
    expect(find.text('Managed by your provider'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(container.read(simpleModeProvider), isTrue);

    await tester.tapAt(tester.getCenter(level));
    await tester.pumpAndSettle();
    expect(find.text('Managed by your provider'), findsOneWidget);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await tester.tap(level);
    await tester.pumpAndSettle();
    await tester.tap(find.text('debug').last);
    await tester.pumpAndSettle();
    expect(container.read(patchClashConfigProvider).logLevel, LogLevel.debug);
    expect(container.read(simpleModeProvider), isTrue);

    await tester.tapAt(tester.getCenter(mode));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(container.read(simpleModeProvider), isFalse);
    expect(
      find.descendant(of: mode, matching: lock(locked: false)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: level, matching: find.byType(SettingLock)),
      findsNothing,
    );

    await tester.tap(mode);
    await tester.pumpAndSettle();
    expect(container.read(simpleModeProvider), isTrue);
    expect(
      find.descendant(of: level, matching: lock(locked: false)),
      findsOneWidget,
    );
  });

  testWidgets(
    'a provider row shows a closed lock, a taken-over one an open lock',
    (tester) async {
      await pumpGeneral(tester);
      expect(
        find.descendant(of: row(), matching: lock(locked: true)),
        findsOneWidget,
      );
      expect(lock(locked: false), findsNothing);
      expect(find.textContaining('An open lock marks'), findsNothing);

      container
          .read(appSettingProvider.notifier)
          .update(
            (state) => state.copyWith(
              ownedSettings: {'app.autoCheckUpdate', 'clash.allow-lan'},
            ),
          );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: row(), matching: lock(locked: true)),
        findsNothing,
      );
      expect(
        find.descendant(of: row(), matching: lock(locked: false)),
        findsOneWidget,
      );
      expect(lock(locked: false), findsOneWidget);
      expect(find.textContaining('An open lock marks'), findsOneWidget);
    },
  );

  testWidgets('a locked theme block shows its lock once, not on nested rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const colored = Profile(
      id: 3,
      label: 'Plan',
      type: ProfileType.url,
      autoUpdateDuration: Duration.zero,
      providerHeaders: {'flclashx-view': 'app.color:#FF5733'},
    );
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([colored])),
        currentProfileIdProvider.overrideWithBuild((_, _) => colored.id),
        noCore(),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container
        .read(viewSizeProvider.notifier)
        .update((_) => const Size(1000, 3000));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ThemeView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SettingLock), findsOneWidget);
  });

  testWidgets('a card that opts out keeps its menu but shows no lock', (
    tester,
  ) async {
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        noCore(),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container
        .read(appSettingProvider.notifier)
        .update(
          (state) => state.copyWith(ownedSettings: {'app.autoCheckUpdate'}),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(
          child: ManagedSetting(
            settingKey: 'app.autoCheckUpdate',
            showsLock: false,
            child: Text('Card'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SettingLock), findsNothing);
    expect(
      find.ancestor(
        of: find.text('Card'),
        matching: find.byType(ContextMenuRegion),
      ),
      findsOneWidget,
    );
  });
}
