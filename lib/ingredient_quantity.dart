const _chineseDigits = <String, int>{
  '零': 0,
  '〇': 0,
  '一': 1,
  '二': 2,
  '两': 2,
  '三': 3,
  '四': 4,
  '五': 5,
  '六': 6,
  '七': 7,
  '八': 8,
  '九': 9,
};
const _places = {'十': 10, '百': 100, '千': 1000};
const _fractions = {
  '½': 1 / 2,
  '¼': 1 / 4,
  '¾': 3 / 4,
  '⅓': 1 / 3,
  '⅔': 2 / 3,
  '⅛': 1 / 8,
};
const _han = '零〇一二两三四五六七八九十百千点';
const _arabicNumber =
    r'(?:\d+(?:\s+|又)\d+\s*/\s*\d+|\d+\s*/\s*\d+|\d*(?:\.\d+)|\d+)';
const _hanNumber = '[$_han]+';
const _hanFraction = '(?:$_hanNumber又)?$_hanNumber分之$_hanNumber';
const _amount = '$_arabicNumber[½¼¾⅓⅔⅛]?|[½¼¾⅓⅔⅛]|半|$_hanFraction|$_hanNumber';
const _units =
    '市斤|市两|千克|公斤|毫克|毫升|量杯|大匙|小匙|汤匙|茶匙|大勺|小勺|汤勺|茶勺|'
    'tsp|tbsp|kg|mg|ml|g|l|升|斤|两|克|匙|勺|个|根|瓣|杯|块|片|颗|把|撮|包|瓶';
final _measurement = RegExp(
  r'(?<![\d./\-−'
  '$_han'
  r'])('
  '$_amount'
  r')(\s*)('
  '$_units'
  r')(?:\s*(半))?(?![a-z])',
  caseSensitive: false,
);
final _range = RegExp(
  '(?:$_amount)\\s*'
  '(?:(?:$_units)?\\s*[-–—~～至到]|(?:$_units)\\s*/)'
  '\\s*(?:$_amount)\\s*(?:$_units)',
  caseSensitive: false,
);
final _nonExact = RegExp(r'适量|少许|若干|酌量|至少|不足|最多|根据口味|可选用量');
final _openEnded = RegExp(r'^\s*(?:多|以上|以下)');
final _rational = RegExp(r'^(?:(\d+)(?:\s+|又))?(\d+)\s*/\s*(\d+)$');
final _trailingFraction = RegExp(r'\d\s*/\s*$');

String quantityText(num value) =>
    value.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

String _halfWidth(String value) => String.fromCharCodes(
  value.codeUnits.map(
    (code) => code >= 0xff01 && code <= 0xff5e ? code - 0xfee0 : code,
  ),
);

double? _chineseValue(String text) {
  final parts = text.split('点');
  if (parts.length > 2 || parts.any((part) => part.isEmpty)) return null;
  var total = 0.0;
  var place = 10000;
  int? digit;
  var explicitZero = false;
  for (final symbol in parts.first.split('')) {
    final next = _chineseDigits[symbol];
    if (next != null) {
      if (digit != null && digit != 0) return null;
      explicitZero = explicitZero || next == 0;
      digit = next;
      continue;
    }
    final nextPlace = _places[symbol];
    if (nextPlace == null ||
        nextPlace >= place ||
        digit == 0 ||
        (digit == null && (symbol != '十' || place != 10000))) {
      return null;
    }
    total += (digit ?? 1) * nextPlace;
    place = nextPlace;
    digit = null;
    explicitZero = false;
  }
  // “一百二” can mean 120 or 102. Require an explicit tens or zero marker.
  if (place >= 100 && place < 10000 && (digit ?? 0) > 0 && !explicitZero) {
    return null;
  }
  total += digit ?? 0;
  if (parts.length == 2) {
    var divisor = 10;
    for (final symbol in parts.last.split('')) {
      final decimal = _chineseDigits[symbol];
      if (decimal == null || symbol == '两') return null;
      total += decimal / divisor;
      divisor *= 10;
    }
  }
  return total;
}

double? readIngredientAmount(String input) {
  final text = _halfWidth(input.trim());
  if (text == '半') return .5;
  if (text.contains('分之')) {
    final parts = text.split('分之');
    if (parts.length != 2) return null;
    final divisor = parts.first.split('又');
    if (divisor.length > 2) return null;
    final whole = divisor.length == 2 ? _chineseValue(divisor.first) : 0.0;
    final denominator = _chineseValue(divisor.last);
    final numerator = _chineseValue(parts.last);
    if (whole == null ||
        denominator == null ||
        denominator <= 0 ||
        numerator == null) {
      return null;
    }
    return whole + numerator / denominator;
  }
  if (_rational.firstMatch(text) case final ratio?) {
    final denominator = int.tryParse(ratio[3]!);
    final numerator = int.tryParse(ratio[2]!);
    if (denominator == null || denominator == 0 || numerator == null) {
      return null;
    }
    return (int.tryParse(ratio[1] ?? '0') ?? 0) + numerator / denominator;
  }
  final fraction = text.isEmpty
      ? null
      : _fractions[text.substring(text.length - 1)];
  if (fraction != null) {
    final whole = text.substring(0, text.length - 1);
    final number = whole.isEmpty ? 0.0 : double.tryParse(whole);
    return number == null ? null : number + fraction;
  }
  return double.tryParse(text) ?? _chineseValue(text);
}

class IngredientQuantity {
  const IngredientQuantity._(this.value, this.unit, this._source, this._match);
  final double value;
  final String unit;
  final String _source;
  final RegExpMatch _match;

  static IngredientQuantity? parse(String text, {bool amountOnly = false}) {
    final normalized = _halfWidth(text);
    if (_range.hasMatch(normalized) || _nonExact.hasMatch(normalized)) {
      return null;
    }
    final matches = _measurement.allMatches(normalized).iterator;
    if (!matches.moveNext()) return null;
    final match = matches.current;
    if (matches.moveNext() ||
        (amountOnly && (match.start != 0 || match.end != text.length))) {
      return null;
    }
    if (_openEnded.hasMatch(normalized.substring(match.end)) ||
        _trailingFraction.hasMatch(normalized.substring(0, match.start))) {
      return null;
    }
    final amount = readIngredientAmount(match[1]!);
    if (amount == null ||
        !amount.isFinite ||
        amount <= 0 ||
        (match[4] != null &&
            (amount != amount.truncate() || match[1]!.contains('/')))) {
      return null;
    }
    return IngredientQuantity._(
      amount + (match[4] == null ? 0 : .5),
      match[3]!,
      text,
      match,
    );
  }

  String get after => _source.substring(_match.end).trimLeft();
  String get original => _source.substring(_match.start, _match.end);

  String display(double scale) => _source.replaceRange(
    _match.start,
    _match.end,
    '${quantityText(value * scale)}${_match[2]}$unit',
  );
}
