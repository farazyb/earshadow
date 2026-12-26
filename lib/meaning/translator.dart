/// Translates English on the phone, with one downloaded model per language.
abstract class Translator {
  Future<bool> hasModel(String language);

  /// Downloads the model, waiting for Wi-Fi; completes once it is there and
  /// throws when it cannot be had.
  Future<void> download(String language);

  /// Call only with the model there: the phone's library would otherwise fetch
  /// it over any network, mobile data included.
  Future<String> translate(String text, String language);
}
