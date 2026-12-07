import 'dart:convert';

import 'mock_server.dart';

const _escape = HtmlEscape();

/// The emulated hosted / 3DS page of [payment].
String renderMockPage({
  required MockPayment payment,
  required List<MockCard> cards,
  required MockScenario scenario,
}) {
  final options = [
    for (final (i, card) in cards.indexed) _cardOption(card, checked: i == 0),
  ].join('\n');
  final provider = payment.provider.name;
  return '''
<!DOCTYPE html>
<html lang="tr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>trph mock · $provider</title>
<style>
  body { font: 16px/1.45 system-ui, sans-serif; margin: 0; background: #f4f5f7; color: #16181d; }
  main { max-width: 420px; margin: 0 auto; padding: 24px 20px 40px; }
  .tag { display: inline-block; font-size: 12px; letter-spacing: .04em; text-transform: uppercase;
         background: #fff3cd; color: #6b4e00; padding: 2px 8px; border-radius: 4px; }
  h1 { font-size: 22px; margin: 12px 0 4px; }
  .amount { font-size: 28px; font-weight: 600; margin: 0 0 20px; }
  fieldset { border: 0; padding: 0; margin: 0 0 20px; }
  legend { font-weight: 600; margin-bottom: 8px; }
  .card { display: grid; grid-template-columns: 24px 1fr; gap: 2px 8px; background: #fff;
          border: 1px solid #d9dce1; border-radius: 10px; padding: 12px; margin-bottom: 8px; cursor: pointer; }
  .card input { grid-row: span 2; margin-top: 4px; }
  .num { font-family: ui-monospace, monospace; }
  .hint { color: #5b6170; font-size: 14px; }
  .actions { display: flex; gap: 12px; }
  button { flex: 1; min-height: 48px; font: inherit; font-weight: 600; border-radius: 10px; cursor: pointer; }
  .approve { background: #1f6f5c; color: #fff; border: 0; }
  .reject { background: #fff; color: #9b1c1c; border: 1px solid #9b1c1c; }
  footer { margin-top: 24px; color: #5b6170; font-size: 13px; }
</style>
</head>
<body>
<main>
  <span class="tag">trph mock · $provider · test only</span>
  <h1>3D Secure</h1>
  <p class="amount">${_escape.convert(payment.amount.toString())}</p>
  <form method="post" action="/mock/complete">
    <input type="hidden" name="token" value="${_escape.convert(payment.token)}">
    <fieldset>
      <legend>Test kartı / Test card</legend>
$options
    </fieldset>
    <div class="actions">
      <button class="reject" type="submit" name="action" value="reject">3DS reddet</button>
      <button class="approve" type="submit" name="action" value="approve">3DS onayla</button>
    </div>
  </form>
  <footer>Scenario: ${_escape.convert(scenario.flag)}. No real card data is accepted here.</footer>
</main>
</body>
</html>
''';
}

String _group(String number) => [
  for (var i = 0; i < number.length; i += 4)
    number.substring(i, i + 4 > number.length ? number.length : i + 4),
].join(' ');

String _cardOption(MockCard card, {required bool checked}) {
  final number = _escape.convert(card.number);
  final grouped = _escape.convert(_group(card.number));
  final label = _escape.convert(card.label);
  return '<label class="card"><input type="radio" name="card" '
      'value="$number"${checked ? ' checked' : ''}> '
      '<span class="num">$grouped</span> '
      '<span class="hint">$label</span></label>';
}
