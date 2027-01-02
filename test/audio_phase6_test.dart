import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/services/player/android_spatial.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const fullVolumeWarning =
      'In bit-perfect mode, Android bypasses app EQ/volume and hands volume '
      'control to the USB DAC. Lower the DAC/headphone volume first — DACs '
      'without hardware volume control may play at full volume.';

  group('Phase 6 — UsbBitPerfectStatus fallback, safety & backwards compat', () {
    test('native_rate fallback never sets active or isEngaged', () {
      final nativeFallback = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': false,
        'active': true, // Even if a buggy map passes true, native_rate must stay false.
        'mixerMode': 'native_rate',
        'nativeRateSupported': true,
        'isCarMode': false,
        'mediaTekCaution': false,
        'deviceId': 11,
        'deviceName': 'Samsung USB-C DAC',
        'sampleRate': 44100,
        'encoding': 'pcm_16bit',
        'supportedSampleRates': [48000, 44100],
        'supportedEncodings': ['pcm_16bit', 'pcm_24bit_packed'],
        'reason': 'hal_unsupported',
      });

      expect(nativeFallback.supported, isFalse);
      expect(nativeFallback.nativeRateSupported, isTrue);
      expect(nativeFallback.active, isFalse);
      expect(nativeFallback.isEngaged, isFalse);
      expect(nativeFallback.isNativeRateActive, isTrue);
      expect(nativeFallback.mixerMode, 'native_rate');
      expect(nativeFallback.sampleRate, 44100);
      expect(nativeFallback.encoding, 'pcm_16bit');
      expect(nativeFallback.supportedSampleRates, [44100, 48000]);
      expect(
        nativeFallback.supportedEncodings,
        ['pcm_16bit', 'pcm_24bit_packed'],
      );
      expect(
        nativeFallback.statusLabel,
        'Bit-perfect unsupported · Native 44.1 kHz mixer active',
      );

      // Even if supported is true, mixerMode=='native_rate' must never engage DSP bypass.
      final capableButDefault = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': true,
        'mixerMode': 'native_rate',
        'nativeRateSupported': true,
        'sampleRate': 48000,
      });
      expect(capableButDefault.active, isFalse);
      expect(capableButDefault.isEngaged, isFalse);
      expect(capableButDefault.isNativeRateActive, isTrue);
      expect(
        capableButDefault.statusLabel,
        'Bit-perfect off · Native 48 kHz mixer active',
      );
    });

    test('nativeRateSupported without active fallback surfaces honest label',
        () {
      final available = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': false,
        'active': false,
        'mixerMode': 'none',
        'nativeRateSupported': true,
        'supportedSampleRates': [44100, 48000],
        'reason': 'hal_unsupported',
      });
      expect(available.isEngaged, isFalse);
      expect(available.isNativeRateActive, isFalse);
      expect(available.supportedSampleRates, [44100, 48000]);
      expect(
        available.statusLabel,
        "Not supported by this device's audio HAL · Native-rate fallback available",
      );
    });

    test('bit_perfect mode engages strictly when supported and active', () {
      final engaged = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': true,
        'mixerMode': 'bit_perfect',
        'nativeRateSupported': true,
        'deviceId': 4,
        'deviceName': 'FiiO KA13',
        'sampleRate': 96000,
        'encoding': 'pcm_24bit_packed',
      });
      expect(engaged.isEngaged, isTrue);
      expect(engaged.active, isTrue);
      expect(engaged.isNativeRateActive, isFalse);
      expect(engaged.mixerMode, 'bit_perfect');
      expect(engaged.statusLabel, 'Active at 96 kHz (24-bit PCM) · FiiO KA13');

      final bogusMode = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': true,
        'mixerMode': 'exclusive_magic',
        'sampleRate': 96000,
      });
      expect(bogusMode.active, isFalse);
      expect(bogusMode.isEngaged, isFalse);
      expect(bogusMode.mixerMode, 'none');
      expect(bogusMode.sampleRate, isNull);
    });

    test('car_mode_blocked, mediaTekCaution, and throttled labels are honest',
        () {
      final carBlocked = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': false,
        'mixerMode': 'none',
        'isCarMode': true,
        'mediaTekCaution': true,
        'reason': 'car_mode_blocked',
      });
      expect(carBlocked.isEngaged, isFalse);
      expect(carBlocked.isCarMode, isTrue);
      expect(carBlocked.mediaTekCaution, isTrue);
      expect(
        carBlocked.statusLabel,
        'Android Auto / Car Mode active — USB direct mode paused',
      );
      expect(
        carBlocked.mediaTekCautionLabel,
        'MediaTek device: rapid USB switching is throttled',
      );

      final carStillEngaged = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': true,
        'mixerMode': 'bit_perfect',
        'isCarMode': true,
        'sampleRate': 48000,
        'reason': 'permission_denied',
      });
      expect(carStillEngaged.isEngaged, isTrue);
      expect(
        carStillEngaged.statusLabel,
        'Active at 48 kHz · Android Auto active (could not disable)',
      );

      final throttledIdle = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': false,
        'mixerMode': 'none',
        'mediaTekCaution': true,
        'reason': 'throttled',
      });
      expect(throttledIdle.isEngaged, isFalse);
      expect(
        throttledIdle.statusLabel,
        'Rapid USB switching throttled — try again shortly',
      );

      final throttledNative = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': false,
        'active': false,
        'mixerMode': 'native_rate',
        'nativeRateSupported': true,
        'sampleRate': 44100,
        'reason': 'throttled',
      });
      expect(throttledNative.isEngaged, isFalse);
      expect(
        throttledNative.statusLabel,
        'Native 44.1 kHz mixer active · Rapid USB switching throttled',
      );

      final throttledActive = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': true,
        'mixerMode': 'bit_perfect',
        'sampleRate': 48000,
        'reason': 'throttled',
      });
      expect(throttledActive.isEngaged, isTrue);
      expect(
        throttledActive.statusLabel,
        'Active at 48 kHz · Rapid USB switching throttled',
      );
    });

    test('engaged with permission_denied surfaces BOTH active state and error',
        () {
      const engagedFull = UsbBitPerfectStatus(
        apiSupported: true,
        deviceConnected: true,
        supported: true,
        active: true,
        mixerMode: 'bit_perfect',
        sampleRate: 96000,
        encoding: 'pcm_24bit_packed',
        reason: 'permission_denied',
      );
      expect(engagedFull.isEngaged, isTrue);
      expect(
        engagedFull.statusLabel,
        'Active at 96 kHz (24-bit PCM) · Could not turn off (permission unavailable)',
      );

      const engagedRateOnly = UsbBitPerfectStatus(
        apiSupported: true,
        deviceConnected: true,
        supported: true,
        active: true,
        mixerMode: 'bit_perfect',
        sampleRate: 44100,
        reason: 'permission_denied',
      );
      expect(
        engagedRateOnly.statusLabel,
        'Active at 44.1 kHz · Could not turn off (permission unavailable)',
      );

      const engagedNoRate = UsbBitPerfectStatus(
        apiSupported: true,
        deviceConnected: true,
        supported: true,
        active: true,
        mixerMode: 'bit_perfect',
        reason: 'permission_denied',
      );
      expect(
        engagedNoRate.statusLabel,
        'Bit-perfect mixer active · Could not turn off (permission unavailable)',
      );

      const inactivePermDenied = UsbBitPerfectStatus(
        apiSupported: true,
        deviceConnected: true,
        supported: true,
        active: false,
        reason: 'permission_denied',
      );
      expect(inactivePermDenied.isEngaged, isFalse);
      expect(
        inactivePermDenied.statusLabel,
        'Audio mixer permission unavailable',
      );
    });

    test('backwards compatible with legacy Phase 3 maps omitting new keys', () {
      final legacyActive = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': true,
        'deviceId': 5,
        'deviceName': 'Legacy DAC',
        'sampleRate': 48000,
        'encoding': 'pcm_16bit',
      });
      expect(legacyActive.isEngaged, isTrue);
      expect(legacyActive.mixerMode, 'bit_perfect');
      expect(legacyActive.nativeRateSupported, isFalse);
      expect(legacyActive.isCarMode, isFalse);
      expect(legacyActive.mediaTekCaution, isFalse);
      expect(legacyActive.mediaTekCautionLabel, isNull);

      final legacyOff = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': false,
      });
      expect(legacyOff.isEngaged, isFalse);
      expect(legacyOff.mixerMode, 'none');

      // Equality and hashCode distinguish new fields.
      expect(
        legacyOff,
        isNot(equals(const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          mediaTekCaution: true,
        ))),
      );
      expect(
        legacyOff,
        isNot(equals(const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          isCarMode: true,
        ))),
      );
      expect(
        legacyOff,
        isNot(equals(const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          nativeRateSupported: true,
        ))),
      );
      expect(
        const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          mixerMode: 'native_rate',
          sampleRate: 44100,
        ),
        isNot(equals(const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          mixerMode: 'none',
        ))),
      );
    });
  });

  group('Phase 6 — OSC / control-char sanitizer', () {
    test('strips unterminated, BEL-terminated, ST-terminated, and mixed OSC',
        () {
      expect(
        AudioRouteInfo.fromMap({'kind': 'usb', 'name': '\x1B]0;evil-no-bel'})
            .name,
        isNull,
      );
      expect(
        AudioRouteInfo.fromMap({'kind': 'usb', 'name': '\x1B]0;ok\x07DAC'})
            .name,
        'DAC',
      );
      expect(
        AudioRouteInfo.fromMap({'kind': 'usb', 'name': '\x1B]0;ok\x1B\\DAC'})
            .name,
        'DAC',
      );
      expect(
        AudioRouteInfo.fromMap(
          {'kind': 'usb', 'name': 'FiiO\x1B]0;evil-no-bel'},
        ).name,
        'FiiO',
      );
      expect(
        AudioRouteInfo.fromMap(
          {'kind': 'usb', 'name': '\x1B]0;evil\x1B[31mDAC\x1B[0m'},
        ).name,
        'DAC',
      );
      expect(
        UsbBitPerfectStatus.fromMap({
          'apiSupported': true,
          'deviceConnected': true,
          'supported': true,
          'deviceName': '\x1B]2;spoof\x07iBasso \x1B]0;tail-no-bel',
        }).deviceName,
        'iBasso',
      );
    });
  });

  group('Phase 6 — UsbBitPerfectControls layout & safety banner', () {
    final states = [
      (
        'native_rate_fallback',
        true,
        const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: false,
          active: false,
          mixerMode: 'native_rate',
          nativeRateSupported: true,
          sampleRate: 44100,
          encoding: 'pcm_16bit',
          reason: 'hal_unsupported',
        ),
        'Bit-perfect unsupported · Native 44.1 kHz mixer active',
        true,
      ),
      (
        'car_mode_mtk',
        true,
        const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          active: false,
          mixerMode: 'none',
          isCarMode: true,
          mediaTekCaution: true,
          reason: 'car_mode_blocked',
        ),
        'Android Auto / Car Mode active — USB direct mode paused',
        true,
      ),
      (
        'engaged_perm_denied_toggle_off',
        false,
        const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          active: true,
          mixerMode: 'bit_perfect',
          sampleRate: 96000,
          encoding: 'pcm_24bit_packed',
          reason: 'permission_denied',
        ),
        'Active at 96 kHz (24-bit PCM) · Could not turn off (permission unavailable)',
        true,
      ),
      (
        'throttled_mtk',
        true,
        const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          active: false,
          mixerMode: 'none',
          mediaTekCaution: true,
          reason: 'throttled',
        ),
        'Rapid USB switching throttled — try again shortly',
        true,
      ),
      (
        'off_and_inactive',
        false,
        const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          active: false,
          mixerMode: 'none',
        ),
        'USB DAC ready · Bit-perfect off',
        false,
      ),
    ];

    for (final size in [const Size(320, 700), const Size(390, 844)]) {
      for (final scale in [1.6, 2.0]) {
        testWidgets(
            'renders warning banner & status lines cleanly at ${size.width.toInt()}x${size.height.toInt()} textScaler=$scale',
            (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          for (final (name, enabled, status, expectedLabel, expectBanner)
              in states) {
            final subject = BehaviorSubject<UsbBitPerfectStatus>.seeded(status);
            await tester.pumpWidget(
              MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(scale),
                ),
                child: MaterialApp(
                  theme: AppTheme().defaultThemeData,
                  home: Scaffold(
                    body: SingleChildScrollView(
                      child: SettingCard(
                        children: [
                          UsbBitPerfectControls(
                            enabled: enabled,
                            statusStream: subject.stream,
                            initialStatus: status,
                            onToggle: (_) {},
                            onRefresh: () {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(
              find.text(expectedLabel),
              findsOneWidget,
              reason: 'Missing label for $name at $size scale=$scale',
            );
            expect(
              find.text(fullVolumeWarning),
              expectBanner ? findsOneWidget : findsNothing,
              reason: 'Banner visibility mismatch for $name',
            );
            if (status.mediaTekCaution) {
              expect(
                find.text('MediaTek device: rapid USB switching is throttled'),
                findsOneWidget,
                reason: 'Missing MediaTek caution for $name',
              );
            } else {
              expect(
                find.text('MediaTek device: rapid USB switching is throttled'),
                findsNothing,
              );
            }
            expect(
              tester.getSize(find.byTooltip('Refresh USB DAC status')).width,
              greaterThanOrEqualTo(48.0),
            );
            expect(
              tester.getSize(find.byTooltip('Refresh USB DAC status')).height,
              greaterThanOrEqualTo(48.0),
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'Layout overflow for $name at $size scale=$scale',
            );
            await subject.close();
          }
        });
      }
    }
  });
}
