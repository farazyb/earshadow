// Intent: "a library list read aloud" on the phone, kept labelled for TalkBack like the
// rest of the app (AGENTS.md: "Keep every control labelled for TalkBack").
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/service/service_client.dart';
import 'package:screenless_shadowing/service/service_controller.dart';
import 'package:screenless_shadowing/ui/library_screen.dart';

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
        initialUrl: '',
        initialToken: '',
        saveSettings: (_, _) async {},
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
    expect(find.bySemanticsLabel('Server address'), findsOneWidget);
    expect(find.bySemanticsLabel('Access token'), findsOneWidget);

    await tester.tap(find.text('Read the library aloud'));
    await settle(tester, () => speaker.spoken.isNotEmpty);

    expect(speaker.spoken.single, startsWith('The library has 2 recordings. 1: Declaration'));
    expect(find.textContaining('The library has 2 recordings'), findsOneWidget);
    // The client's request timeouts run on the fake clock; let them expire.
    await tester.pump(const Duration(minutes: 31));
    semantics.dispose();
  });
}
