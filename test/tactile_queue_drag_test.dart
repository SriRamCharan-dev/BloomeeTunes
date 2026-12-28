import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/liquid_queue_rows.dart';
import 'package:Bloomee/screens/widgets/up_next_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

class _RecordingQueuePlayer extends TestMusicPlayer {
  final List<(int, int)> moves = [];

  @override
  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    moves.add((oldIndex, newIndex));
    final list = [...queue.value];
    if (oldIndex < 0 || oldIndex >= list.length) return;
    var target = newIndex;
    if (oldIndex < target) target--;
    target = target.clamp(0, list.length - 1);
    if (oldIndex == target) return;
    list.insert(target, list.removeAt(oldIndex));
    queue.add(list);
  }
}

Widget _wrapQueue(
  BloomeePlayerCubit cubit, {
  required Widget child,
  bool disableAnimations = false,
}) {
  return BlocProvider.value(
    value: cubit,
    child: MaterialApp(
      theme: AppTheme().defaultThemeData,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(390, 844),
          disableAnimations: disableAnimations,
        ),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  setUp(() {
    AfterglowPrefs.liquidQueueAnimations.value = true;
  });

  tearDown(() {
    AfterglowPrefs.liquidQueueAnimations.value = true;
  });

  testWidgets(
      'mobile touch drag lifts tinted glass, tilts, shows Plays next drop slot, reorders and settles with ripple',
      (tester) async {
    final player = _RecordingQueuePlayer();
    final cubit = BloomeePlayerCubit(player);
    addTearDown(() async {
      await cubit.close();
      await player.closeStreams();
    });

    await tester.pumpWidget(
      _wrapQueue(
        cubit,
        child: const SingleChildScrollView(
          padding: EdgeInsets.all(16),
          child: LiquidQueueRows(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final handles = find.byIcon(Icons.drag_indicator_rounded);
    expect(handles, findsWidgets);

    // Drag from the outer edge of the 40x52 six-dot handle (not just the icon
    // glyph) to confirm the full mobile touch target captures the drag.
    final start = tester.getCenter(handles.at(2)) + const Offset(-14, 14);
    final top = tester.getCenter(handles.at(0));

    final gesture = await tester.startGesture(start);
    await tester.pump();
    // Move laterally + upward so velocity-driven tilt is clearly engaged.
    await gesture.moveBy(const Offset(18, -24));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveTo(Offset(top.dx + 12, top.dy + 14));
    await tester.pump(const Duration(milliseconds: 40));

    expect(find.byKey(const ValueKey('tactile_drag_proxy')), findsOneWidget);
    final tiltTransform = tester.widget<Transform>(
      find.byKey(const ValueKey('tactile_drag_proxy_tilt')),
    );
    final rotZ = tiltTransform.transform.entry(1, 0);
    expect(rotZ.abs(), greaterThan(0.001));

    expect(find.byKey(const ValueKey('tactile_drop_slot')), findsOneWidget);
    expect(find.byKey(const ValueKey('tactile_plays_next_badge')), findsOneWidget);
    expect(find.text('Plays next'), findsOneWidget);

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Settle ripple appears on dropped track right after reorder completes.
    expect(find.byKey(const ValueKey('tactile_settle_ripple')), findsOneWidget);
    expect(player.moves, isNotEmpty);
    expect(player.moves.last, (3, 1));
    expect(player.queueTracks[1].title, 'Queue track 3');

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tactile_drop_slot')), findsNothing);
    expect(find.byKey(const ValueKey('tactile_settle_ripple')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'mobile mouse drag downward uses accurate post-to-pre-removal index and hides Plays next on non-top slot',
      (tester) async {
    final player = _RecordingQueuePlayer();
    final cubit = BloomeePlayerCubit(player);
    addTearDown(() async {
      await cubit.close();
      await player.closeStreams();
    });

    await tester.pumpWidget(
      _wrapQueue(
        cubit,
        child: const SingleChildScrollView(
          padding: EdgeInsets.all(16),
          child: LiquidQueueRows(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final handles = find.byIcon(Icons.drag_indicator_rounded);
    final start = tester.getCenter(handles.at(0));
    final slot1 = tester.getCenter(handles.at(1));
    final slot2 = tester.getCenter(handles.at(2));

    final gesture = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveTo(slot1);
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveTo(Offset(slot2.dx - 10, slot2.dy + 6));
    // First pump starts the 150ms Plays next badge fade-out; second completes it.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.byKey(const ValueKey('tactile_drag_proxy')), findsOneWidget);
    expect(find.byKey(const ValueKey('tactile_drop_slot')), findsOneWidget);
    expect(find.byKey(const ValueKey('tactile_plays_next_badge')), findsNothing);

    await gesture.up();
    await tester.pump();
    await tester.pumpAndSettle();

    // Moving absIdx 1 down to upcoming slot 1 (absIdx 2) must pass pre-removal
    // index 3 so QueueManager.moveTrack places it at index 2 (not a no-op).
    expect(player.moves.last, (1, 3));
    expect(player.queueTracks[2].title, 'Queue track 1');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'reduced motion disables glass lift, tilt, and settle ripple while keeping drop slot and reordering',
      (tester) async {
    final player = _RecordingQueuePlayer();
    final cubit = BloomeePlayerCubit(player);
    addTearDown(() async {
      await cubit.close();
      await player.closeStreams();
    });

    await tester.pumpWidget(
      _wrapQueue(
        cubit,
        disableAnimations: true,
        child: const SingleChildScrollView(
          padding: EdgeInsets.all(16),
          child: LiquidQueueRows(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final handles = find.byIcon(Icons.drag_indicator_rounded);
    final gesture = await tester.startGesture(tester.getCenter(handles.at(2)));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveTo(tester.getCenter(handles.at(0)));
    await tester.pump(const Duration(milliseconds: 40));

    expect(find.byKey(const ValueKey('tactile_drag_proxy')), findsNothing);
    expect(find.byKey(const ValueKey('tactile_drop_slot')), findsOneWidget);
    expect(find.text('Plays next'), findsOneWidget);

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const ValueKey('tactile_settle_ripple')), findsNothing);
    await tester.pumpAndSettle();
    expect(player.queueTracks[1].title, 'Queue track 3');
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile queue preserves accessibility/keyboard reorder semantics',
      (tester) async {
    final semHandle = tester.ensureSemantics();

    final player = _RecordingQueuePlayer();
    final cubit = BloomeePlayerCubit(player);
    addTearDown(() async {
      await cubit.close();
      await player.closeStreams();
    });

    await tester.pumpWidget(
      _wrapQueue(
        cubit,
        child: const SingleChildScrollView(
          padding: EdgeInsets.all(16),
          child: LiquidQueueRows(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final reorderable = find.byType(ReorderableListView);

    // Confirm at least one descendant carries ReorderableListView's custom
    // Move to start / Move up semantics actions.
    final rootNode = tester.getSemantics(reorderable);
    var foundAction = false;
    void visit(SemanticsNode node) {
      if (node.getSemanticsData().customSemanticsActionIds?.isNotEmpty ??
          false) {
        foundAction = true;
      }
      node.visitChildren((child) {
        visit(child);
        return !foundAction;
      });
    }

    visit(rootNode);
    semHandle.dispose();
    expect(foundAction, isTrue);
  });

  testWidgets(
      'desktop UpNextPanel supports tactile mouse drag with Plays next slot and settle ripple',
      (tester) async {
    final player = _RecordingQueuePlayer();
    final cubit = BloomeePlayerCubit(player);
    addTearDown(() async {
      await cubit.close();
      await player.closeStreams();
    });

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 840);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: MaterialApp(
          theme: AppTheme().defaultThemeData,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: UpNextPanel(
              peekHeight: 60,
              parentHeight: 840,
              isDesktopMode: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final row3 = find.text('Queue track 3');
    final row1 = find.text('Queue track 1');
    final gesture = await tester.startGesture(
      tester.getCenter(row3),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveBy(const Offset(14, -22));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveTo(tester.getCenter(row1));
    await tester.pump(const Duration(milliseconds: 40));

    expect(find.byKey(const ValueKey('tactile_drag_proxy')), findsOneWidget);
    expect(find.byKey(const ValueKey('tactile_drop_slot')), findsOneWidget);
    expect(find.text('Plays next'), findsOneWidget);

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('tactile_settle_ripple')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(player.queueTracks[1].title, 'Queue track 3');
    expect(tester.takeException(), isNull);
  });
}
