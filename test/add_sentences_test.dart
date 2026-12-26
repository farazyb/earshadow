// Intent (approved plan, "My sentences"): from Packs, Add my sentences takes a
// name and one sentence per line, marks a sentence over 12 words as long
// without refusing it, plays the first before saving, and opens filled in for
// text shared from another app. Packs the owner added can be removed after one
// confirmation, with their progress, their review schedule and their practice
// history (the captain's ask when the daily session was joined with this).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/review/history.dart';

import 'support/fakes.dart';
import 'support/shell.dart';

const _thirteen =
    'Could you tell me where I can find the nearest train station from here?';

void main() {
  Future<void> openAdd(WidgetTester tester) async {
    await tester.tap(find.text('Packs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add my sentences'));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  bool canPress(WidgetTester tester, String label) => tester
      .widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text(label),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
      )
      .enabled;

  testWidgets('typed lines are saved under the name, long ones marked', (
    tester,
  ) async {
    final s = Shell();
    await s.pump(tester);
    await openAdd(tester);
    expect(canPress(tester, 'Save as a pack'), isFalse);
    expect(canPress(tester, 'Listen to the first'), isFalse);

    await tester.enterText(field('Name'), 'At work');
    await tester.enterText(
      field('One sentence per line'),
      'Can we move the meeting?\n\n$_thirteen\n',
    );
    await tester.pump();

    expect(find.textContaining('2 sentences.'), findsOneWidget);
    expect(find.text('Sentence 2 is long: 14 words'), findsOneWidget);
    expect(find.textContaining('Sentence 1 is long'), findsNothing);

    await tester.tap(find.text('Listen to the first'));
    await tester.pumpAndSettle();
    expect(s.speaker.spoken, ['Can we move the meeting?']);
    expect(s.saved, isEmpty);

    await tester.tap(find.text('Save as a pack'));
    await tester.pumpAndSettle();

    expect(s.saved.single.$1, 'At work');
    expect(s.saved.single.$2, ['Can we move the meeting?', _thirteen]);
    expect(find.text('Saved At work to Packs.'), findsOneWidget);
    expect(field('Name'), findsNothing);
  });

  testWidgets('a failed save says why and keeps what was typed', (
    tester,
  ) async {
    final s = Shell()
      ..saveFails = "The phone's voice could not read sentence 1, "
          'so nothing was saved.';
    await s.pump(tester);
    await openAdd(tester);
    await tester.enterText(field('Name'), 'At work');
    await tester.enterText(field('One sentence per line'), 'See you soon.');
    await tester.pump();

    await tester.tap(find.text('Save as a pack'));
    await tester.pumpAndSettle();

    expect(find.text(s.saveFails!), findsOneWidget);
    expect(find.text('See you soon.'), findsOneWidget);
    expect(canPress(tester, 'Save as a pack'), isTrue);
  });

  testWidgets('the screen cannot be left while the clips are being made', (
    tester,
  ) async {
    final s = Shell()..saveGate = Completer<void>();
    await s.pump(tester);
    await openAdd(tester);
    await tester.enterText(field('Name'), 'At work');
    await tester.enterText(field('One sentence per line'), 'See you soon.');
    await tester.pump();
    await tester.tap(find.text('Save as a pack'));
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Making the voice: 0 of 1 done.'), findsOneWidget);

    s.saveGate!.complete();
    await tester.pumpAndSettle();
    expect(field('Name'), findsNothing);
  });

  testWidgets('text shared from another app opens the screen filled in', (
    tester,
  ) async {
    final s = Shell();
    await s.pump(tester);

    s.share!(['The library opens at nine.', 'It closes at six.']);
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextField>(field('One sentence per line'))
          .controller!
          .text,
      'The library opens at nine.\nIt closes at six.',
    );
    expect(s.saved, isEmpty);
  });

  testWidgets('listening during a session pauses it first', (tester) async {
    final s = Shell();
    await s.pump(tester);
    await tester.tap(find.text('Start practice'));
    await tester.pump();
    await tester.tap(find.text('Start now'));
    await tester.pumpAndSettle();
    s.share!(['It closes at six.']);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Listen to the first'));
    await tester.pumpAndSettle();

    expect(s.session.calls, ['pause']);
    expect(s.speaker.spoken.last, 'It closes at six.');
  });

  testWidgets('an added pack is removed with its progress after one yes', (
    tester,
  ) async {
    TryRecord tried(String packId) => TryRecord(
      time: DateTime.now(),
      packId: packId,
      sentenceId: 's1',
      seconds: 3.2,
    );
    final s = Shell(
      packs: [threeSentencePack()],
      history: [tried('three'), tried('other')],
      stored: {
        'review.three': '{"s1":[1,20000,0,0,0]}',
        'meanings.es.three': '{"s1":["One.","Uno."]}',
        'progress.three': 2,
        'lastPackId': 'three',
        'mastery.mastered.three': <String>['s1'],
        'mastery.skipped.three': <String>['s2'],
        'mastery.mastered.other': <String>['s1'],
      },
    );
    await s.pump(tester);
    await tester.tap(find.text('Packs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Three'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Remove this pack'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    expect(s.removed, isEmpty);

    await tester.tap(find.byTooltip('Remove this pack'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(s.removed, ['three']);
    expect(s.prefs.getKeys(), {'welcome.done', 'mastery.mastered.other'});
    expect(s.history.map((r) => r.packId), ['other']);
    // Back on Packs, without it.
    expect(find.text('Add my sentences'), findsOneWidget);
    expect(find.text('Three'), findsNothing);
  });

  testWidgets('the pack that came with the app cannot be removed', (
    tester,
  ) async {
    final s = Shell(
      packs: [
        Pack(
          id: 'gettysburg-sample',
          title: 'Gettysburg Address, sample',
          language: 'en',
          license: 'Public domain',
          location: const PackLocation.asset('assets/packs/gettysburg'),
          sentences: threeSentencePack().sentences,
        ),
      ],
    );
    await s.pump(tester);
    await tester.tap(find.text('Packs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gettysburg Address, sample'));
    await tester.pumpAndSettle();

    expect(find.text('Practise this pack'), findsOneWidget);
    expect(find.byTooltip('Remove this pack'), findsNothing);
  });
}
