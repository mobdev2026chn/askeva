import 'dart:convert';

import 'package:askeva_app/api/api_client.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/payments_repository.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/appointments_screen.dart'
    show appointmentPaymentAmount, appointmentPaymentDate, appointmentPaymentMethodLabel, filterAppointmentPayments;
import 'package:askeva_app/widgets/appointment_sheets.dart'
    show appointmentAgentDepartment, appointmentFormAgents, appointmentFormDepartments;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Sheet 4 bugs 060 (New Appointment agents/departments), 063 (session kept
// alive with the refresh token) and 068 (Appointments › Payments).

Map<String, dynamic> _agent(String email, {bool appointment = true, String? dept, bool config = true}) => {
      'email': email,
      'username': email.split('@').first,
      'agentType': {'appointment': appointment},
      if (config) 'config': {'appointment': {'department': ?dept}},
    };

PaymentTransactionDto _txn(Map<String, dynamic> j) => PaymentTransactionDto.fromJson(j);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('060 New Appointment agents and departments', () {
    final agents = [
      _agent('a@x.com', dept: 'Sales'),
      _agent('b@x.com', dept: 'Support'),
      _agent('c@x.com', dept: 'Sales'),
      _agent('d@x.com', appointment: false, dept: 'HR'),
      _agent('e@x.com', config: false),
    ];

    test('owner and admin see every appointment agent', () {
      for (final role in ['client', 'Admin']) {
        final list = appointmentFormAgents(agents, role: role, email: 'a@x.com');
        expect(list.map((a) => a['email']), ['a@x.com', 'b@x.com', 'c@x.com']);
      }
    });

    test('an agent sees only themselves', () {
      final list = appointmentFormAgents(agents, role: 'agent', email: 'B@X.com');
      expect(list.map((a) => a['email']), ['b@x.com']);
      expect(appointmentFormAgents(agents, role: 'agent', email: ''), isEmpty);
    });

    test('departments come from those agents, once each, in order', () {
      final visible = appointmentFormAgents(agents, role: 'client');
      expect(appointmentFormDepartments(visible), ['Sales', 'Support']);
      expect(appointmentAgentDepartment(_agent('z@x.com', dept: '  Ops ')), 'Ops');
      expect(appointmentAgentDepartment({'email': 'q'}), '');
    });
  });

  group('063 expired access token is renewed, not signed out', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Session expiredSession({String? refresh = 'rt-1'}) => Session()
      ..token = 'old'
      ..email = 'me@x.com'
      ..expiresAt = DateTime.now().subtract(const Duration(minutes: 1))
      ..refreshToken = refresh;

    test('a session past its expiry with a refresh token still counts as signed in', () {
      expect(expiredSession().isAuthenticated, isTrue);
      expect(expiredSession(refresh: null).isAuthenticated, isFalse);
    });

    test('a request with an expired token refreshes first, then sends the new token', () async {
      final session = expiredSession();
      final calls = <String>[];
      final future = DateTime.now().add(const Duration(minutes: 15));
      await http.runWithClient(() async {
        final body = await ApiClient(session).get('/anything');
        expect(body, {'ok': true});
      }, () => MockClient((req) async {
            calls.add('${req.method} ${req.url.path}');
            if (req.url.path.endsWith('/users/refresh-token')) {
              expect(jsonDecode(req.body), {'refreshToken': 'rt-1'});
              return http.Response(jsonEncode({'token': 'new', 'expirationTime': future.millisecondsSinceEpoch ~/ 1000}), 200);
            }
            expect(req.headers['Authorization'], 'Bearer new');
            return http.Response(jsonEncode({'ok': true}), 200);
          }));
      expect(calls, ['POST /v1/users/refresh-token', 'GET /v1/anything']);
      expect(session.token, 'new');
      expect(session.isSessionExpired, isFalse);
      expect((await SharedPreferences.getInstance()).getString('auth_token'), 'new');
    });

    test('TOKEN_EXPIRED from the server renews the token and retries once', () async {
      final session = Session()
        ..token = 'old'
        ..refreshToken = 'rt-2';
      var hits = 0;
      await http.runWithClient(() async {
        expect(await ApiClient(session).post('/thing', body: {'a': 1}), {'done': true});
      }, () => MockClient((req) async {
            if (req.url.path.endsWith('/users/refresh-token')) {
              return http.Response(jsonEncode({'token': 'fresh'}), 200);
            }
            hits++;
            if (req.headers['Authorization'] == 'Bearer old') {
              return http.Response(jsonEncode({'code': 'TOKEN_EXPIRED', 'message': 'expired'}), 401);
            }
            return http.Response(jsonEncode({'done': true}), 200);
          }));
      expect(hits, 2);
      expect(session.token, 'fresh');
    });

    test('a refused refresh ends the session', () async {
      final session = expiredSession();
      await http.runWithClient(() async {
        await expectLater(ApiClient(session).get('/anything'), throwsA(isA<ApiException>()));
      }, () => MockClient((req) async => http.Response('{"message":"bad"}', 401)));
      expect(session.token, isNull);
    });
  });

  group('068 Appointments › Payments', () {
    final all = [
      _txn({'_id': '1', 'type': 'appointment', 'orderId': 'ORD-1', 'status': 'success', 'amount': 1250, 'method': 'upi', 'recipientId': '9198'}),
      _txn({'_id': '2', 'type': 'order', 'orderId': 'ORD-2', 'status': 'success', 'amount': 10}),
      _txn({'_id': '3', 'type': 'appointment', 'orderId': 'ORD-3', 'status': 'pending', 'amount': 99.5, 'method': 'cash', 'transactionId': 'TXN-77'}),
      _txn({'_id': '4', 'type': 'appointment', 'orderId': 'ORD-4', 'status': 'failed', 'amount': 1000000, 'method': 'netbanking'}),
    ];

    test('only appointment transactions are listed', () {
      expect(PaymentsRepository.appointmentTransactions(all).map((t) => t.id), ['1', '3', '4']);
    });

    test('status filter and search', () {
      final appts = PaymentsRepository.appointmentTransactions(all);
      expect(filterAppointmentPayments(appts).length, 3);
      expect(filterAppointmentPayments(appts, status: 'Pending').map((t) => t.id), ['3']);
      expect(filterAppointmentPayments(appts, status: 'Success').map((t) => t.id), ['1']);
      expect(filterAppointmentPayments(appts, status: 'Failed').map((t) => t.id), ['4']);
      expect(filterAppointmentPayments(appts, search: 'ord-4').map((t) => t.id), ['4']);
      expect(filterAppointmentPayments(appts, search: 'txn-77').map((t) => t.id), ['3']);
      expect(filterAppointmentPayments(appts, search: '9198').map((t) => t.id), ['1']);
    });

    test('method, amount and date as the web shows them', () {
      expect(appointmentPaymentMethodLabel('upi'), 'UPI');
      expect(appointmentPaymentMethodLabel('netbanking'), 'Net Banking');
      expect(appointmentPaymentMethodLabel('wallet'), 'wallet');
      expect(appointmentPaymentAmount(100), '₹100');
      expect(appointmentPaymentAmount(1250), '₹1,250');
      expect(appointmentPaymentDate(null), '—');
      expect(appointmentPaymentDate(DateTime(2026, 3, 7, 9, 5)), '07/03/26, 09:05');
    });
  });
}
