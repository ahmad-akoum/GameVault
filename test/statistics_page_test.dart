import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/calendar_day.dart';
import 'package:gamevault/models/play_session.dart';
import 'package:gamevault/services/recorded_statistics.dart';
import 'package:gamevault/ui/statistics_calendar.dart';

void main() {
  for (final width in [320.0, 720.0, 1280.0]) {
    testWidgets(
      'calendar day selection and keyboard navigation at width $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final selected = ValueNotifier<DateTime?>(null);
        addTearDown(selected.dispose);
        final now = DateTime.utc(2024, 3, 12);
        final record = PlaySession(
          id: 'cal',
          title: 'Day fixture',
          gameId: 7,
          startedAt: DateTime.utc(2024, 3, 5),
          endedAt: DateTime.utc(2024, 3, 5, 1),
          lastObservedAt: DateTime.utc(2024, 3, 5, 1),
          seconds: 3600,
          activeSeconds: 1900,
          daily: {'2024-03-05': 3600},
          activeDaily: {'2024-03-05': 1900},
        );
        final index = RecordedStatistics([record]);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: Colors.teal,
                brightness: width == 720 ? Brightness.dark : Brightness.light,
              ),
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: ValueListenableBuilder(
                  valueListenable: selected,
                  builder: (context, date, _) => StatisticsCalendar(
                    recorded: index,
                    active: true,
                    today: now,
                    selected: date,
                    onSelect: (day) => selected.value = day,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Incomplete'), findsOneWidget);
        final march5 = find.byTooltip('2024-03-05 · 31m 40s');
        expect(march5, findsOneWidget);
        await tester.tap(march5);
        await tester.pumpAndSettle();
        expect(calendarKey(selected.value!), '2024-03-05');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(
          calendarKey(selected.value!),
          width < 610 ? '2024-03-06' : '2024-03-12',
        );
        final prev = find.byTooltip(
          width < 610 ? 'Previous calendar month' : 'Previous calendar year',
        );
        await tester.tap(prev);
        await tester.pumpAndSettle();
        expect(
          find.text(width < 610 ? 'February 2024' : '2023'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
