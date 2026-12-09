import 'package:intl/intl.dart';

/// Common currencies, ordered roughly by how many people use them.
const currencies = [
  'USD',
  'EUR',
  'INR',
  'GBP',
  'BDT',
  'PKR',
  'JPY',
  'CNY',
  'CAD',
  'AUD',
  'NZD',
  'SGD',
  'MYR',
  'IDR',
  'PHP',
  'THB',
  'VND',
  'KRW',
  'AED',
  'SAR',
  'QAR',
  'KWD',
  'TRY',
  'BRL',
  'MXN',
  'ARS',
  'CLP',
  'COP',
  'ZAR',
  'NGN',
  'KES',
  'EGP',
  'CHF',
  'SEK',
  'NOK',
  'DKK',
  'PLN',
  'CZK',
  'HUF',
  'RUB',
  'UAH',
  'HKD',
  'TWD',
  'NPR',
  'LKR',
];

/// Digits after the decimal point (ISO 4217).
int minorDigits(String currency) {
  const zero = {'JPY', 'KRW', 'VND', 'CLP', 'IDR', 'HUF', 'ISK', 'UGX', 'XAF', 'XOF'};
  const three = {'KWD', 'BHD', 'OMR', 'JOD', 'TND', 'LYD', 'IQD'};
  if (zero.contains(currency)) return 0;
  if (three.contains(currency)) return 3;
  return 2;
}

int _pow10(int n) {
  var p = 1;
  for (var i = 0; i < n; i++) {
    p *= 10;
  }
  return p;
}

String formatMoney(int minor, String currency, {bool sign = false}) {
  final digits = minorDigits(currency);
  final f = NumberFormat.simpleCurrency(name: currency, decimalDigits: digits);
  final text = f.format(minor.abs() / _pow10(digits));
  if (minor < 0) return '-$text';
  return sign && minor > 0 ? '+$text' : text;
}

/// Plain number for text fields: 1234 cents -> "12.34".
String formatPlain(int minor, String currency) {
  final digits = minorDigits(currency);
  if (digits == 0) return '$minor';
  final p = _pow10(digits);
  final frac = (minor.abs() % p).toString().padLeft(digits, '0');
  return '${minor < 0 ? '-' : ''}${minor.abs() ~/ p}.$frac';
}

/// Parses "12.5", "12,50", "1,234.56" into minor units. Null if invalid.
int? parseMoney(String input, String currency) {
  final s = input.trim().replaceAll(' ', '');
  if (s.isEmpty || !RegExp(r'^[\d.,]+$').hasMatch(s)) return null;
  final digits = minorDigits(currency);
  // The decimal separator is the last '.' or ',' when either both kinds
  // appear ("1,234.50") or it appears once with few enough digits after it
  // ("12,5"). Otherwise separators are thousands groups ("1,000").
  final lastSep = s.lastIndexOf(RegExp(r'[.,]'));
  var whole = s, frac = '';
  if (lastSep >= 0) {
    final after = s.length - lastSep - 1;
    final bothKinds = s.contains('.') && s.contains(',');
    final once = RegExp(r'[.,]').allMatches(s).length == 1;
    if (bothKinds || (once && after > 0 && after <= digits)) {
      whole = s.substring(0, lastSep);
      frac = s.substring(lastSep + 1);
    }
  }
  whole = whole.replaceAll(RegExp(r'[.,]'), '');
  if (frac.contains(RegExp(r'[.,]')) || frac.length > digits) return null;
  final p = _pow10(digits);
  return int.parse(whole.isEmpty ? '0' : whole) * p + (frac.isEmpty ? 0 : int.parse(frac.padRight(digits, '0')));
}

/// Like [parseMoney], but also does simple maths so a bill can be typed as
/// it is read: "45+12.5+8", "120/4", "3*15". Returns minor units, or null if
/// the text isn't a valid positive amount.
int? parseAmount(String input, String currency) {
  final s = input.replaceAll('×', '*').replaceAll('÷', '/').replaceAll(RegExp(r'\s'), '');
  if (s.isEmpty || s.length > 120) return null;
  if (!RegExp(r'[+*/]|(?<=.)-').hasMatch(s)) return parseMoney(input, currency);
  final tokens = RegExp(r'[0-9.,]+|[+\-*/]').allMatches(s).map((m) => m[0]!).toList();
  if (tokens.join() != s) return null;
  final unit = pow10(minorDigits(currency));
  double? number(String t) {
    final minor = parseMoney(t, currency);
    return minor == null ? null : minor / unit;
  }

  // term (+|- term)* ; term = number ((*|/) number)*
  var i = 0;
  double? term() {
    if (i >= tokens.length) return null;
    var v = number(tokens[i++]);
    while (v != null && i < tokens.length && (tokens[i] == '*' || tokens[i] == '/')) {
      final op = tokens[i++];
      final n = i < tokens.length ? number(tokens[i++]) : null;
      if (n == null || (op == '/' && n == 0)) return null;
      v = op == '*' ? v * n : v / n;
    }
    return v;
  }

  var total = term();
  while (total != null && i < tokens.length) {
    final op = tokens[i++];
    if (op != '+' && op != '-') return null;
    final t = term();
    if (t == null) return null;
    total = op == '+' ? total + t : total - t;
  }
  if (total == null || total <= 0 || total * unit > 1e15) return null;
  return (total * unit).round();
}

/// True when [input] uses maths, so the UI can show the result.
bool isAmountMaths(String input) => RegExp(r'[+*/×÷]|(?<=\d)-').hasMatch(input);

int pow10(int n) {
  var r = 1;
  for (var k = 0; k < n; k++) {
    r *= 10;
  }
  return r;
}
