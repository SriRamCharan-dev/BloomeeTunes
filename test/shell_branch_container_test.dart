import 'package:Bloomee/routes/shell_branch_container.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _StatefulLabel extends StatefulWidget {
  const _StatefulLabel({required this.label});
  final String label;

  @override
  State<_StatefulLabel> createState() => _StatefulLabelState();
}

class _StatefulLabelState extends State<_StatefulLabel> {
  int count = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => setState(() => count++),
      child: Text('${widget.label}:$count'),
    );
  }
}

void main() {
  Widget harness(int currentIndex, {bool disableAnimations = false}) {
    return MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(400, 800),
          disableAnimations: disableAnimations,
        ),
        child: Scaffold(
          body: ShellBranchContainer(
            currentIndex: currentIndex,
            children: const [
              _StatefulLabel(label: 'Home'),
              _StatefulLabel(label: 'Explore'),
              _StatefulLabel(label: 'Library'),
              _StatefulLabel(label: 'Search'),
              _StatefulLabel(label: 'Settings'),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('Switching Search -> Library clears Search quickly without lingering',
      (tester) async {
    await tester.pumpWidget(harness(3));
    expect(find.text('Search:0'), findsOneWidget);
    expect(find.text('Library:0'), findsNothing);

    await tester.pumpWidget(harness(2));
    // Early frame: both transition, Library is immediately mounted/visible.
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.text('Library:0'), findsOneWidget);

    // By ~110ms outgoing Search (index 3, painted later in Stack) is already offstage.
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('Search:0'), findsNothing);
    expect(find.text('Library:0'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('Search:0'), findsNothing);
    expect(find.text('Library:0'), findsOneWidget);
  });

  testWidgets('Rapid multi-tab taps preserve state and never keep >2 visible',
      (tester) async {
    await tester.pumpWidget(harness(0));
    await tester.tap(find.text('Home:0'));
    await tester.pump();
    expect(find.text('Home:1'), findsOneWidget);

    await tester.pumpWidget(harness(1));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pumpWidget(harness(3));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pumpWidget(harness(2));
    await tester.pump(const Duration(milliseconds: 20));

    final visibleLabels = ['Home', 'Explore', 'Library', 'Search', 'Settings']
        .where((name) => find.textContaining('$name:').evaluate().isNotEmpty)
        .toList();
    expect(visibleLabels.length, lessThanOrEqualTo(2));
    expect(visibleLabels, contains('Library'));

    await tester.pumpAndSettle();
    expect(find.text('Library:0'), findsOneWidget);
    expect(find.text('Search:0'), findsNothing);

    // Returning to Home verifies branch state was preserved.
    await tester.pumpWidget(harness(0));
    await tester.pumpAndSettle();
    expect(find.text('Home:1'), findsOneWidget);
  });

  testWidgets('Reduced motion switches instantly with no exiting branch',
      (tester) async {
    await tester.pumpWidget(harness(3, disableAnimations: true));
    await tester.pumpWidget(harness(2, disableAnimations: true));
    await tester.pump();
    expect(find.text('Search:0'), findsNothing);
    expect(find.text('Library:0'), findsOneWidget);
  });
}
