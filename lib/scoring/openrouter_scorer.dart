import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../engine/ports.dart';
import '../pack/pack.dart';
import 'wav.dart';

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
      request.headers.contentType = ContentType.json;
      try {
        request.headers
            .set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      } on FormatException {
        // A pasted key with a stray character no header can carry. The
        // error's text holds the key.
        request.abort();
        throw const ScoringFailure(
          ScoringProblem.keyRefused,
          'the key cannot be sent',
        );
      }
      // Without a length the body goes out in chunks, which not every server
      // reads.
      final bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close().timeout(timeout);
      final text =
          await response.transform(utf8.decoder).join().timeout(timeout);
      if (response.statusCode != 200) {
        throw _refusal(response.statusCode, _error(text));
      }
      // A provider that fails after the status line has gone out answers 200
      // with an error in place of the reply.
      final error = _error(text);
      if (error != null) {
        final code = error['code'];
        throw _refusal(code is int ? code : 200, error);
      }
      return _parse(text);
    } on ScoringFailure {
      rethrow;
    } on Object catch (e) {
      // Only the error's type goes into the message: a transport error's
      // text can carry the request's address and headers.
      request?.abort();
      final unreachable = e is SocketException ||
          e is HttpException ||
          e is TlsException ||
          e is TimeoutException;
      throw ScoringFailure(
        unreachable ? ScoringProblem.unreachable : ScoringProblem.unusable,
        'request failed: ${e.runtimeType}',
      );
    }
  }

  /// The `error` object of a reply, if it holds one.
  static Map<String, dynamic>? _error(String body) {
    try {
      final error = (jsonDecode(body) as Map<String, dynamic>)['error'];
      return error is Map<String, dynamic> ? error : null;
    } on Object {
      return null;
    }
  }

  /// Statuses and `metadata` fields as OpenRouter documents them under "API
  /// Error Handling" and "Limits".
  static ScoringFailure _refusal(int status, Map<String, dynamic>? error) {
    final metadata = error?['metadata'];
    final meta = metadata is Map ? metadata : const <String, dynamic>{};
    final source = meta['limit_source'];
    // A 403 can also be this one recording being blocked, which says nothing
    // about the next.
    final blocked = meta['error_type'] == 'content_policy_violation' ||
        meta['error_type'] == 'refusal' ||
        meta.containsKey('patterns') ||
        meta.containsKey('flagged_input');
    final problem = switch (status) {
      401 => ScoringProblem.keyRefused,
      // Requests still being billed fill this budget, and it empties by itself.
      402 when source == 'openrouter_in_flight_budget' => ScoringProblem.busy,
      402 => ScoringProblem.noCredit,
      403
          when source == 'openrouter_key_limit' ||
              source == 'openrouter_guardrail_budget' ||
              source == 'openrouter_workspace_budget' =>
        ScoringProblem.noCredit,
      403 when !blocked => ScoringProblem.keyRefused,
      404 => ScoringProblem.modelRefused,
      400 when '${error?['message']}'.contains('not a valid model') =>
        ScoringProblem.modelRefused,
      408 || 429 || >= 500 => ScoringProblem.busy,
      _ => ScoringProblem.unusable,
    };
    return ScoringFailure(problem, 'OpenRouter answered $status');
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
      throw const ScoringFailure(
        ScoringProblem.unusable,
        'the reply held no usable scores',
      );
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
