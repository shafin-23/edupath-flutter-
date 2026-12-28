import 'package:edupath/core/providers.dart';
import 'package:edupath/core/sync/sync_models.dart';
import 'package:edupath/core/widgets/connectivity_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeSyncController extends SyncController {
  _FakeSyncController(this._initial);

  final SyncState _initial;

  @override
  SyncState build() => _initial;
}

void main() {
  testWidgets('hides banner when online and fully synced', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isOnlineProvider.overrideWith((_) => Stream.value(true)),
          syncControllerProvider.overrideWith(
            () => _FakeSyncController(const SyncState()),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: ConnectivityBanner())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Offline'), findsNothing);
    expect(find.textContaining('Sync'), findsNothing);
  });

  testWidgets('shows pending local change count when offline', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isOnlineProvider.overrideWith((_) => Stream.value(false)),
          syncControllerProvider.overrideWith(
            () => _FakeSyncController(
              const SyncState(status: SyncStatus.offline, pendingCount: 3),
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: ConnectivityBanner())),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Offline • 3 study change(s) saved locally'),
      findsOneWidget,
    );
  });
}
