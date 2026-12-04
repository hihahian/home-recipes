final _range = RegExp(r'\d\s*[-–—~～至到]\s*\d');
final _amountPattern = RegExp(
  r'(?<![\d.\-])(\d+\s+\d+/\d+|\d+/\d+|\d+(?:\.\d+)?|[½¼¾⅓⅔⅛])(\s*)(千克|公斤|kg|毫升|ml|量杯|大匙|小匙|汤匙|茶匙|克|g|个|根|瓣|杯|块|片|颗|勺)(?![a-z])',
  caseSensitive: false,
);
const _fractions = {
  '½': 1 / 2,
  '¼': 1 / 4,
  '¾': 3 / 4,
  '⅓': 1 / 3,
  '⅔': 2 / 3,
  '⅛': 1 / 8,
};

String quantityText(num value) =>
    value.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

class IngredientQuantity {
  const IngredientQuantity._(this.value, this.unit, this._match);
  final double value;
  final String unit;
  final RegExpMatch _match;

  static IngredientQuantity? parse(String text) {
    if (_range.hasMatch(text)) return null;
    final match = _amountPattern.firstMatch(text);
    if (match == null || _amountPattern.allMatches(text).length != 1) {
      return null;
    }
    var value = 0.0;
    for (final part in match[1]!.split(RegExp(r'\s+'))) {
      final pieces = part.split('/');
      final n = _fractions[part] ?? double.tryParse(pieces.first);
      final d = pieces.length == 2 ? double.tryParse(pieces.last) : 1.0;
      if (n == null || d == null || d == 0) return null;
      value += n / d;
    }
    if (!value.isFinite || value <= 0) return null;
    return IngredientQuantity._(value, match[3]!, match);
  }

  String get after => _match.input.substring(_match.end).trimLeft();
  String display(double scale) => _match.input.replaceRange(
    _match.start,
    _match.end,
    '${quantityText(value * scale)}${_match[2]}$unit',
  );
}
