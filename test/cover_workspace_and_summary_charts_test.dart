import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro/providers.dart';
import 'package:micro/screens/cover_workspace_view.dart';
import 'package:micro/screens/dashboard_screen.dart';
import 'package:micro/widgets/summary_charts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Neutral Cover Workspace', () {
    test('computeNeutralQueueCounts counts jobs accurately by stage', () {
      final jobs = [
        {'id': 1, 'status': 'Nothing', 'client_name': 'Secret Co', 'total_cost': 5000},
        {'id': 2, 'status': 'Ongoing', 'client_name': 'Hidden Client', 'total_cost': 9000},
        {'id': 3, 'status': 'Ongoing'},
        {'id': 4, 'status': 'Ready'},
        {'id': 5, 'status': 'Done'},
      ];

      final counts = computeNeutralQueueCounts(jobs);
      expect(counts['queued'], 1);
      expect(counts['ongoing'], 2);
      expect(counts['ready'], 1);
      expect(counts['done'], 1);
      expect(counts['active'], 4);
    });

    test('findJobByExactBill matches only exact bill_no or fallback id', () {
      final jobs = [
        {'id': 1, 'bill_no': '88', 'client_name': 'Confidential Steel'},
        {'id': 2, 'bill_no': '880', 'client_name': 'Other Co'},
        {'id': 9, 'bill_no': '', 'client_name': 'No Bill Co'},
      ];

      expect(findJobByExactBill(jobs, '88')?['client_name'], 'Confidential Steel');
      expect(findJobByExactBill(jobs, ' #88 ')?['client_name'], 'Confidential Steel');
      expect(findJobByExactBill(jobs, '8'), isNull); // Never partial matches
      expect(findJobByExactBill(jobs, 'Confidential'), isNull); // Never matches client
      expect(findJobByExactBill(jobs, '9')?['client_name'], 'No Bill Co');
      expect(findJobByExactBill(jobs, ''), isNull);
    });

    testWidgets(
      'CoverWorkspaceView bill search reveals only matching bill and Hide Result conceals it',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final container = ProviderContainer(
          overrides: [
            activeJobsProvider.overrideWith(
              (ref) async => [
                {
                  'id': 10,
                  'bill_no': '88',
                  'client_name': 'Confidential Steel Works',
                  'client_phone': '9999988888',
                  'total_cost': 45000,
                  'target_qty': 10,
                  'delivered_sum': 0,
                  'paid_sum': 0,
                  'piece_done_sum': 0.0,
                  'created_at': '2026-12-01T10:00:00',
                  'status': 'Ongoing',
                },
                {
                  'id': 11,
                  'bill_no': '89',
                  'client_name': 'Private Builders',
                  'total_cost': 12000,
                  'target_qty': 5,
                  'delivered_sum': 0,
                  'paid_sum': 0,
                  'piece_done_sum': 0.0,
                  'created_at': '2026-12-01T11:00:00',
                  'status': 'Ready',
                },
              ],
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: CoverWorkspaceView(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Search exact bill #88
        await tester.enterText(find.byType(TextField), '#88');
        await tester.tap(find.text('Find Bill'));
        await tester.pumpAndSettle();

        expect(find.textContaining('Confidential Steel Works'), findsOneWidget);
        expect(find.textContaining('Private Builders'), findsNothing);

        // Hide Result clears single job card
        await tester.tap(find.text('Hide Result'));
        await tester.pumpAndSettle();

        expect(find.textContaining('Confidential Steel Works'), findsNothing);
        expect(find.textContaining('Private Builders'), findsNothing);
      },
    );

    testWidgets(
      'Ctrl + H toggles between CoverWorkspaceView and ActiveJobsView',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({'cover_workspace_on_startup': true});
        final container = ProviderContainer(
          overrides: [
            activeJobsProvider.overrideWith((ref) async => const []),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(0.7),
                ),
                child: child!,
              ),
              home: const DashboardScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(container.read(coverWorkspaceVisibleProvider), isTrue);

        // Press Ctrl + H -> shows Active Jobs
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyH);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyH);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(container.read(coverWorkspaceVisibleProvider), isFalse);

        // Press Ctrl + H again -> hides back to Cover Workspace
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyH);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyH);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(container.read(coverWorkspaceVisibleProvider), isTrue);
      },
    );

    testWidgets(
      'Non-Windows builds skip CoverWorkspaceView and land directly on ActiveJobsView',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({'cover_workspace_on_startup': true});
        final container = ProviderContainer(
          overrides: [
            coverWorkspaceSupportedProvider.overrideWithValue(false),
            activeJobsProvider.overrideWith((ref) async => const []),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(0.7),
                ),
                child: child!,
              ),
              home: const DashboardScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Dashboard'), findsOneWidget);
        expect(find.text('WORKSHOP OVERVIEW'), findsNothing);
        expect(find.byTooltip('Cover Screen (Hide Jobs)'), findsNothing);
        expect(container.read(coverWorkspaceVisibleProvider), isFalse);
      },
    );

    testWidgets(
      'CoverWorkspaceView hides sensitive client names/amounts and reveals Active Jobs on tap',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final container = ProviderContainer(
          overrides: [
            activeJobsProvider.overrideWith(
              (ref) async => [
                {
                  'id': 10,
                  'bill_no': '88',
                  'client_name': 'Confidential Steel Works',
                  'client_phone': '9999988888',
                  'total_cost': 45000,
                  'status': 'Ongoing',
                },
                {
                  'id': 11,
                  'bill_no': '89',
                  'client_name': 'Private Builders',
                  'total_cost': 12000,
                  'status': 'Ready',
                },
              ],
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: CoverWorkspaceView(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('WORKSHOP OVERVIEW'), findsOneWidget);
        expect(find.text('Client & Price Details Hidden'), findsNothing);
        expect(find.text('Daily Counter Checklist'), findsOneWidget);

        // Zero sensitive data exposed
        expect(find.textContaining('Confidential'), findsNothing);
        expect(find.textContaining('Private Builders'), findsNothing);
        expect(find.textContaining('9999988888'), findsNothing);
        expect(find.textContaining('45000'), findsNothing);
        expect(find.textContaining('₹'), findsNothing);

        // Aggregate queue counts are hidden by default until user taps drop arrow
        expect(find.text('Active Orders'), findsNothing);
        expect(find.text('WORKSHOP FLOOR QUEUE (SUMMARY COUNTS)'), findsOneWidget);

        await tester.tap(find.text('WORKSHOP FLOOR QUEUE (SUMMARY COUNTS)'));
        await tester.pumpAndSettle();

        expect(find.text('Active Orders'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);

        // Reveal action flips provider state
        expect(container.read(coverWorkspaceVisibleProvider), isTrue);
        await tester.tap(find.text('Open Active Jobs').first);
        await tester.pump();
        expect(container.read(coverWorkspaceVisibleProvider), isFalse);
      },
    );

    testWidgets('CoverWorkspaceView renders cleanly on narrow mobile viewport', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeJobsProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            home: CoverWorkspaceView(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New Job Order'), findsOneWidget);
      expect(find.text('Sync & Settings'), findsOneWidget);
    });
  });

  group('Summary Charts helpers and widgets', () {
    test('formatCompactRupees formats small, thousand, lakh and crore values', () {
      expect(formatCompactRupees(450), '₹450');
      expect(formatCompactRupees(12000), '₹12k');
      expect(formatCompactRupees(150000), '₹1.5L');
      expect(formatCompactRupees(25000000), '₹2.5Cr');
    });

    test('buildCashFlowSeries aggregates daily buckets for <= 14 day range', () {
      final buckets = buildCashFlowSeries(
        startDate: DateTime(2026, 11, 25),
        endDate: DateTime(2026, 11, 28),
        inflows: [
          {'date': '2026-11-25T10:00:00', 'amount': 2000},
          {'date': '2026-11-25T16:00:00', 'amount': 500},
          {'date': '2026-11-28T09:00:00', 'amount': 4000},
        ],
        outflows: [
          {'date': '2026-11-26T18:00:00', 'amount': 1200},
        ],
      );

      expect(buckets.length, 4);
      expect(buckets[0].inflow, 2500);
      expect(buckets[0].outflow, 0);
      expect(buckets[1].outflow, 1200);
      expect(buckets[3].inflow, 4000);
    });

    test('buildCashFlowSeries aggregates weekly and monthly buckets cleanly', () {
      final weekly = buildCashFlowSeries(
        startDate: DateTime(2026, 11, 1),
        endDate: DateTime(2026, 11, 30),
        inflows: [
          {'date': '2026-11-02T10:00:00', 'amount': 3000},
          {'date': '2026-11-05T10:00:00', 'amount': 1000},
        ],
        outflows: const [],
      );
      expect(weekly.length, 5);
      expect(weekly.first.inflow, 4000);

      final monthly = buildCashFlowSeries(
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2026, 12, 31),
        inflows: [
          {'date': '2026-03-15T10:00:00', 'amount': 7500},
        ],
        outflows: [
          {'date': '2026-03-20T10:00:00', 'amount': 2500},
        ],
      );
      expect(monthly.length, 12);
      expect(monthly[2].inflow, 7500);
      expect(monthly[2].outflow, 2500);
    });

    testWidgets('Summary chart cards render cleanly with populated and empty data', (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final buckets = [
        const CashFlowBucket(label: '1 Nov', inflow: 8000, outflow: 3000),
        const CashFlowBucket(label: '8 Nov', inflow: 5500, outflow: 2200),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const SummaryKpiGrid(
                    netBilled: 20000,
                    cashCollected: 13500,
                    workerPayouts: 5200,
                    pendingDues: 6500,
                  ),
                  CashFlowTrendCard(buckets: buckets),
                  const BillingBreakdownDonutCard(
                    collected: 13500,
                    pendingDues: 6500,
                    discounts: 1000,
                    scrap: 500,
                    netBilled: 20000,
                  ),
                  const JobStatusDistributionCard(
                    statusCounts: {
                      'Nothing': 1,
                      'Ongoing': 3,
                      'Ready': 2,
                      'Done': 4,
                    },
                  ),
                  const MaterialVsProductChartCard(
                    materialsIn: {'Steel Sheet': 40, 'Angle Bar': 20},
                    productsOut: {'Gate Frame': 15},
                  ),
                  // Empty states
                  const CashFlowTrendCard(buckets: []),
                  const BillingBreakdownDonutCard(
                    collected: 0,
                    pendingDues: 0,
                    discounts: 0,
                    scrap: 0,
                    netBilled: 0,
                  ),
                  const JobStatusDistributionCard(statusCounts: {}),
                  const MaterialVsProductChartCard(
                    materialsIn: {},
                    productsOut: {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cash Flow Trend'), findsNWidgets(2));
      expect(find.text('Billing & Collection Mix'), findsNWidgets(2));
      expect(find.text('Order Status Pipeline'), findsNWidgets(2));
      expect(find.text('Top Materials & Dispatched Output'), findsNWidgets(2));
      expect(find.text('10 Jobs'), findsOneWidget);
      expect(find.text('Steel Sheet'), findsOneWidget);
      expect(find.text('Gate Frame'), findsOneWidget);
    });
  });
}
