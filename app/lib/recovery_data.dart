import 'package:bip39/bip39.dart' as bip39;

String parseRecoveryWords(String input) {
  final text = input.trim().toLowerCase();
  if (text.length > 4096) throw const FormatException('Invalid recovery file');
  final List<String> words;
  if (RegExp(r'^\d').hasMatch(text)) {
    final ordered = List<String?>.filled(24, null);
    final pair = RegExp(r'(\d{1,2})\.\s*([a-z]+)');
    for (final m in pair.allMatches(text)) {
      final i = int.parse(m[1]!) - 1;
      if (i < 0 || i >= 24 || ordered[i] != null) {
        throw const FormatException('Invalid recovery file');
      }
      ordered[i] = m[2];
    }
    if (ordered.contains(null) || text.replaceAll(pair, '').trim().isNotEmpty) {
      throw const FormatException('Invalid recovery file');
    }
    words = ordered.cast<String>();
  } else {
    words = text.split(RegExp(r'\s+'));
  }
  final phrase = words.join(' ');
  if (words.length != 24 || !bip39.validateMnemonic(phrase)) {
    throw const FormatException(
      'Enter 24 valid recovery words in the correct order',
    );
  }
  return phrase;
}

String recoveryFile(String phrase) {
  final words = parseRecoveryWords(phrase).split(' ');
  String cell(int i) => '${(i + 1).toString().padLeft(2)}. ${words[i]}';
  return [
    for (var i = 0; i < 12; i++) '${cell(i).padRight(18)}${cell(i + 12)}',
    '',
  ].join('\n');
}
