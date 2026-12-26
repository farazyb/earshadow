// Intent: "a library list read aloud" on the phone, kept labelled for TalkBack like the
// rest of the app (AGENTS.md: "Keep every control labelled for TalkBack").
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/service/service_client.dart';
import 'package:screenless_shadowing/service/service_controller.dart';
import 'package:screenless_shadowing/ui/library_screen.dart';
import 'package:screenless_shadowing/ui/server_screen.dart';

import 'support/fake_service.dart';

/// The screen's HTTP chain hops between real I/O and the test's fake clock, so
/// alternate real waiting with pumping until [done] holds (or 30 s pass).
Future<void> settle(WidgetTester tester, bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
}

void main() {
  testWidgets('the server address and token are labelled and saved', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final saved = <(String, String)>[];
    await tester.pumpWidget(MaterialApp(
      home: ServerScreen(
        initialUrl: '',
        initialToken: '',
        save: (url, token) async => saved.add((url, token)),
      ),
    ));

    expect(find.bySemanticsLabel('Server address'), findsOneWidget);
    expect(find.bySemanticsLabel('Access token'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'http://10.0.2.2:8765');
    await tester.enterText(find.byType(TextField).last, testToken);
    await tester.tap(find.text('Save server settings'));
    await tester.pump();

    expect(saved, [('http://10.0.2.2:8765', testToken)]);
    semantics.dispose();
  });

  // Bug: the server fields left this screen, so a wrong or missing address was
  // reported here with no way to change it.
  testWidgets('the server settings are reachable and the library reloads after',
      (tester) async {
    HttpOverrides.global = null;
    final status = ValueNotifier<String>('');
    final service = await tester.runAsync(FakeService.start);
    addTearDown(() => service!.stop());
    var url = '';
    await tester.pumpWidget(MaterialApp(
      home: LibraryScreen(
        controller: () => ServiceController(
          client: ServiceClient(url, testToken),
          speaker: InstantSpeaker(),
          packsRoot: () async => Directory.systemTemp,
          status: status,
        ),
        status: status,
        onServer: () async => url = service!.url.toString(),
      ),
    ));
    await settle(tester, () => status.value.isNotEmpty);
    await tester.pump();
    expect(find.textContaining('server address'), findsOneWidget);

    await tester.tap(find.text('Server settings'));
    await settle(
      tester,
      () => find.textContaining('Make a pack from').evaluate().isNotEmpty,
    );

    expect(find.textContaining('Declaration of Independence'), findsOneWidget);
    expect(find.textContaining('server address'), findsNothing);
    // The client's request timeouts run on the fake clock; let them expire.
    await tester.pump(const Duration(minutes: 31));
  });

  testWidgets('lists the library with labelled buttons and reads it aloud',
      (tester) async {
    // The widget test binding answers every HttpClient request with 400 unless
    // its override is cleared; this test talks to a real local server.
    HttpOverrides.global = null;
    final semantics = tester.ensureSemantics();
    final speaker = InstantSpeaker();
    final status = ValueNotifier<String>('');
    final service = await tester.runAsync(FakeService.start);
    final root = Directory.systemTemp.createTempSync('packs');
    addTearDown(() async {
      await service!.stop();
      root.deleteSync(recursive: true);
    });
    ServiceController build() => ServiceController(
          client: ServiceClient(service!.url.toString(), testToken),
          speaker: speaker,
          packsRoot: () async => root,
          status: status,
        );

    await tester.pumpWidget(MaterialApp(
      home: LibraryScreen(
        controller: build,
        status: status,
        onServer: () async {},
      ),
    ));
    await settle(
      tester,
      () =>
          find.textContaining('Make a pack from').evaluate().isNotEmpty,
    );

    expect(find.bySemanticsLabel('Read the library aloud'), findsOneWidget);
    expect(
        find.bySemanticsLabel(
            'Make a pack from Declaration of Independence, about 10 minutes'),
        findsOneWidget);
    // tool/screen_off_session.sh finds this button by the same label.
    expect(find.bySemanticsLabel('Download finished packs'), findsOneWidget);

    await tester.tap(find.text('Read the library aloud'));
    await settle(tester, () => speaker.spoken.isNotEmpty);

    expect(speaker.spoken.single, startsWith('The library has 2 recordings. 1: Declaration'));
    expect(find.textContaining('The library has 2 recordings'), findsOneWidget);
    // The client's request timeouts run on the fake clock; let them expire.
    await tester.pump(const Duration(minutes: 31));
    semantics.dispose();
  });
}
