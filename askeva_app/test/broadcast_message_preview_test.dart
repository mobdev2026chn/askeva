import 'package:askeva_app/api/reports_repository.dart';
import 'package:askeva_app/widgets/broadcast_message_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(body: Center(child: SizedBox(width: 220, child: child))),
    );

void main() {
  // The shape GET /users/campaignInfo returns for a template broadcast
  // (CAMP-39050 on the web shows "Demo Template" + its body).
  final templateRecord = {
    'to': '917904532349',
    'data': {
      'to': '917904532349',
      'status': 'delivered',
      'createdAt': '2026-12-02T12:47:00.000Z',
      'type': 'template',
      'template': {
        'headerType': 'text',
        'header': 'Demo Template',
        'message': 'This is the demo template to check the whatsapp flow created.',
        'footer': 'Team AskEva',
        'actions': [
          {'type': 'url', 'text': 'Visit site'},
          {'type': 'quickReply', 'text': 'Stop'},
        ],
      },
    },
  };

  testWidgets('a template broadcast shows its header, body, footer and buttons', (t) async {
    final rec = CampaignDetailRecord.fromJson(templateRecord, 1);
    await t.pumpWidget(_host(BroadcastMessagePreview(data: rec.data, fallbackText: rec.message)));

    expect(find.text('Demo Template'), findsOneWidget);
    expect(find.text('This is the demo template to check the whatsapp flow created.'), findsOneWidget);
    expect(find.text('Team AskEva'), findsOneWidget);
    expect(find.text('Visit site'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    expect(find.textContaining('Greeting'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('a plain text broadcast shows its text', (t) async {
    final rec = CampaignDetailRecord.fromJson({
      'data': {'type': 'text', 'text': {'body': 'Hello from the shop'}},
    }, 1);
    await t.pumpWidget(_host(BroadcastMessagePreview(data: rec.data)));
    expect(find.text('Hello from the shop'), findsOneWidget);
  });

  testWidgets('an interactive button message shows header, body and buttons', (t) async {
    await t.pumpWidget(_host(const BroadcastMessagePreview(data: {
      'type': 'interactive',
      'interactive': {
        'type': 'button',
        'header': {'type': 'text', 'text': 'Order update'},
        'body': {'text': 'Your order is out for delivery'},
        'action': {
          'buttons': [
            {'type': 'reply', 'reply': {'title': 'Track'}},
          ],
        },
      },
    })));
    expect(find.text('Order update'), findsOneWidget);
    expect(find.text('Your order is out for delivery'), findsOneWidget);
    expect(find.text('Track'), findsOneWidget);
  });

  testWidgets('nothing to draw falls back to the campaign text, never a made-up greeting', (t) async {
    await t.pumpWidget(_host(const BroadcastMessagePreview(data: {}, fallbackText: 'Campaign body')));
    expect(find.text('Campaign body'), findsOneWidget);

    await t.pumpWidget(_host(const BroadcastMessagePreview(data: {})));
    expect(find.text('No preview available'), findsOneWidget);
  });

  test('carousel button labels follow the web', () {
    expect(carouselButtonLabel('visitWebsite'), 'Visit Website');
    expect(carouselButtonLabel('Buy Now'), 'Buy Now');
    expect(carouselButtonLabel(''), '');
  });
}
