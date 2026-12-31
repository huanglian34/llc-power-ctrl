import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import 'package:llc_power_app/providers/app_providers.dart';
import 'package:llc_power_app/theme/app_theme.dart';
import 'package:llc_power_app/ui/app_localizations.dart';
import 'package:llc_power_app/widgets/prism_components.dart';
import 'package:llc_power_app/widgets/update_dialog.dart';

class _FakeUpdateNotifier extends UpdateNotifier {
  final UpdateState _seed;

  _FakeUpdateNotifier(this._seed);

  @override
  UpdateState build() => _seed;
}

void main() {
  testWidgets('Update dialog lays out cleanly on 390px mobile screen',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final seeded = UpdateState(
      status: UpdateStatus.available,
      currentVersion: '1.0.0',
      latestRelease: ReleaseInfo(
        tagName: 'v1.0.1',
        version: '1.0.1',
        title: 'v1.0.1',
        changelog:
            '- feat: riverpod refactor, logo, animations, github auto-update (v1.0.1)\n'
            '- 修改上位机前备份\n'
            '- 首次提交',
        publishedAt: DateTime(2026, 12, 18),
        htmlUrl: 'https://github.com/huanglian34/llc-power-ctrl/releases/latest',
        matchedAsset: const ReleaseAsset(
          name: 'llc_power_app-v1.0.1-windows-x64.zip',
          downloadUrl: 'https://example.com/app.zip',
          sizeBytes: 18255708,
        ),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          autoInitProvider.overrideWithValue(false),
          updateProvider.overrideWith(() => _FakeUpdateNotifier(seeded)),
        ],
        child: PrismApp(
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
          localizationsDelegates: appLocalizationsDelegates,
          theme: buildAppTheme(SeedTheme.shadcn, false),
          builder: (_, child) => ViewScope(
            size: const Size(390, 844),
            isMobile: true,
            child: child!,
          ),
          home: Builder(
            builder: (context) => Surface(
              color: SurfaceLevel.page.colorOf(context.colorScheme),
              child: Center(
                child: PrismButton(
                  label: 'open',
                  onPressed: () => showUpdateDialog(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final dialogCard = find.byKey(const ValueKey('prism_modal_surface'));
    final dialogRect = tester.getRect(dialogCard);
    expect(dialogRect.left, greaterThanOrEqualTo(18));
    expect(dialogRect.right, lessThanOrEqualTo(372));

    expect(find.text('发现新版本 v1.0.1'), findsOneWidget);
    expect(find.text('立即下载'), findsOneWidget);
    expect(find.text('稍后'), findsOneWidget);
    expect(find.text('跳过此版本'), findsOneWidget);
    expect(find.text('查看发行页面'), findsOneWidget);

    final laterRect = tester.getRect(find.text('稍后'));
    final skipRect = tester.getRect(find.text('跳过此版本'));
    expect((laterRect.center.dy - skipRect.center.dy).abs(), lessThan(4));
    expect(skipRect.left, greaterThan(laterRect.right));
  });
}
