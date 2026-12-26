import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../engine/ports.dart';
import '../pack/pack.dart';
import 'wav.dart';

/// The scoring service could not be reached or answered unusably.
class ScoringFailure implements Exception {
  const ScoringFailure(this.message);
  final String message;

  @override
  String toString() => 'ScoringFailure: $message';
}

/// Scores an attempt by sending the recording and the sentence's text to an
/// audio-input model on OpenRouter and reading three 0 to 100 marks back.
///
/// The model judges against the sentence text, not against the reference
/// audio, and its marks vary somewhat between tries; they gate progress, they
/// are not a measurement.
class OpenRouterScorer implements AttemptScorer {
  OpenRouterScorer({
    required this.apiKey,
    this.model = defaultModel,
    this.baseUrl = 'https://openrouter.ai/api/v1',
    this.timeout = const Duration(seconds: 30),
    HttpClient? client,
  }) : _client = (client ?? HttpClient())..connectionTimeout = timeout;

  static const defaultModel = 'google/gemini-3.5-flash-lite';

  /// Quieter than this, a 16-bit recording holds only room noise (about 0.5%
  /// of full scale), and a model asked to judge it would invent a score.
  static const speechPeak = 160;

  final String apiKey;
  final String model;
  final String baseUrl;
  final Duration timeout;
  final HttpClient _client;

  @override
  Future<AttemptScore> score(Sentence sentence, List<int> wav) async {
    if (wavPeak(wav) < speechPeak) throw const AttemptNotHeard();
    final body = jsonEncode({
      'model': model,
      'temperature': 0,
      'response_format': {'type': 'json_object'},
      'messages': [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': _prompt(sentence.text)},
            {
              'type': 'input_audio',
              'input_audio': {'data': base64Encode(wav), 'format': 'wav'},
            },
          ],
        },
      ],
    });
    HttpClientRequest? request;
    try {
      // connectionTimeout bounds the lookup and connect; the system's own
      // limit would leave a weak signal silent for about two minutes.
      request = await _client.postUrl(Uri.parse('$baseUrl/chat/completions'));
      request.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      // Without a length the body goes out in chunks, which not every server
      // reads.
      final bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close().timeout(timeout);
      final text =
          await response.transform(utf8.decoder).join().timeout(timeout);
      if (response.statusCode != 200) {
        throw ScoringFailure('OpenRouter answered ${response.statusCode}');
      }
      return _parse(text);
    } on ScoringFailure {
      rethrow;
    } on Object catch (e) {
      // Only the error's type goes into the message: a transport error's
      // text can carry the request's address and headers.
      request?.abort();
      throw ScoringFailure('request failed: ${e.runtimeType}');
    }
  }

  AttemptScore _parse(String responseBody) {
    try {
      final reply = jsonDecode(responseBody) as Map<String, dynamic>;
      final first = (reply['choices'] as List).first as Map<String, dynamic>;
      final content = (first['message'] as Map<String, dynamic>)['content'];
      final json = jsonDecode(_stripFence(content as String))
          as Map<String, dynamic>;
      int mark(String key) {
        final v = (json[key] as num).round();
        if (v < 0 || v > 100) throw const FormatException('out of range');
        return v;
      }

      return AttemptScore(
        vocabulary: mark('vocabulary'),
        pronunciation: mark('pronunciation'),
        fluency: mark('fluency'),
        weakestWord: _word(json['weakestWord']),
      );
    } on Object {
      throw const ScoringFailure('the reply held no usable scores');
    }
  }

  /// The word is spoken aloud, so anything that is not one short word is dropped.
  static String? _word(Object? value) {
    if (value is! String) return null;
    final word = value.trim();
    return RegExp(r"^[A-Za-z][A-Za-z'-]{0,29}$").hasMatch(word) ? word : null;
  }

  // Models sometimes wrap JSON in a code fence even in JSON mode.
  static String _stripFence(String s) {
    final t = s.trim();
    if (!t.startsWith('```')) return t;
    return t
        .replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '')
        .replaceFirst(RegExp(r'\s*```$'), '');
  }

  static String _prompt(String sentence) => '''
You are a strict English pronunciation coach. The learner was asked to repeat this sentence aloud:

"$sentence"

The attached audio is the learner's attempt. Mark it 0 to 100 on three parts:
- vocabulary: how completely and correctly they said the sentence's words (dropped, added or wrong words lower it)
- pronunciation: how clearly and correctly the sounds, word stress and intonation were produced
- fluency: how natural the pace, pauses and rhythm were

If the audio holds no speech, or speech unrelated to the sentence, give 0 for all three.
Also name the one word of the sentence that was least clear or missing, spelled as in the sentence.
Answer with only a JSON object: {"vocabulary": n, "pronunciation": n, "fluency": n, "weakestWord": "word"}
''';
}
