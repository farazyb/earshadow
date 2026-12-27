/// Tells the learner's voice from the room in the levels of one take, given in
/// dBFS, one for each tenth of a second.
class SpeechLevel {
  /// In a quiet room anything above this is speech.
  static const _floorDb = -35.0;

  /// A room whose quietest tenth of the take stays above this is loud: with a
  /// fixed floor its noise reads as speech and the turn runs to its limit. The
  /// trial's quiet takes sat under -55, its loud ones near -35.
  static const _loudRoomDb = -45.0;

  /// In a loud room speech is within this of the take's loud syllables. More
  /// than 12 leaves the trial's loud room reading as speech.
  static const _belowVoiceDb = 12.0;

  /// The take's voice is its third loudest reading, so that the turn tone
  /// heard through the loudspeaker, or one knock, does not set it.
  static const _rank = 3;

  final _sorted = <double>[];

  /// Whether the reading is speech, judged by the take's readings so far.
  bool add(double db) {
    var at = _sorted.length;
    while (at > 0 && _sorted[at - 1] > db) {
      at--;
    }
    _sorted.insert(at, db);
    var floor = _floorDb;
    final room = _sorted[_sorted.length ~/ 10];
    if (room > _loudRoomDb && _sorted.length >= _rank) {
      final voice = _sorted[_sorted.length - _rank];
      if (voice - _belowVoiceDb > floor) floor = voice - _belowVoiceDb;
    }
    return db > floor;
  }
}
