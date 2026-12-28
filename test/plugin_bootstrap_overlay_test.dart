import 'dart:async';
import 'dart:convert';

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/plugins/services/plugin_repository_service.dart';
import 'package:Bloomee/screens/widgets/plugin_bootstrap_overlay.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeSettingsDao implements SettingsDAO {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('PluginRepositoryService defaults to 35s timeout and retries timeouts',
      () async {
    expect(PluginRepositoryService.defaultTimeout, const Duration(seconds: 35));
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      if (calls == 1) {
        throw TimeoutException('Simulated slow connection');
      }
      return http.Response(
        jsonEncode({
          'schema_version': '1',
          'name': 'Test Repo',
          'description': 'Mock repository',
          'plugins': <dynamic>[],
        }),
        200,
      );
    });
    final service = PluginRepositoryService(settingsDao: _FakeSettingsDao());
    final model = await service.fetchRepository(
      'https://example.test/bex-factory.json',
      timeout: const Duration(seconds: 2),
      maxRetries: 2,
      client: client,
    );
    expect(calls, 2);
    expect(model.name, 'Test Repo');
  });

  testWidgets('PluginBootstrapErrorBody renders Skip for now inside Material',
      (tester) async {
    var skipped = false;
    var retried = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme().defaultThemeData,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          color: const Color(0xFF060608),
          child: Center(
            child: PluginBootstrapErrorBody(
              onRetry: () => retried = true,
              onSkip: () => skipped = true,
              errors: const ['TimeoutException after 0:00:35.000000'],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Skip for now'), findsOneWidget);
    expect(find.text('TimeoutException after 0:00:35.000000'), findsOneWidget);
    await tester.tap(find.text('Skip for now'));
    expect(skipped, isTrue);
    expect(retried, isFalse);
  });

  testWidgets(
      'PluginBootstrapNoInternetBody offers Skip for now and invokes callback',
      (tester) async {
    var skipped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme().defaultThemeData,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          color: const Color(0xFF060608),
          child: Center(
            child: PluginBootstrapNoInternetBody(
              onRetry: () {},
              onSkip: () => skipped = true,
              onExit: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Skip for now'));
    expect(skipped, isTrue);
  });
}
