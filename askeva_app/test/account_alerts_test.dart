import 'package:flutter_test/flutter_test.dart';

import 'package:askeva_app/api/auth_repository.dart';
import 'package:askeva_app/widgets/account_alerts.dart';

final _now = DateTime(2026, 11, 21, 17, 3);

List<AccountAlertKind> _kinds({WalletStatus? wallet, UserPlan? plan}) =>
    accountAlerts(wallet: wallet, plan: plan, now: _now).map((a) => a.kind).toList();

void main() {
  const standard = UserPlan(name: 'STANDARD', validity: '2026-12-01');

  test('the web screenshot: ₹83.43 left, plan ends in 10 days', () {
    final alerts = accountAlerts(wallet: const WalletStatus(balance: 83.43), plan: standard, now: _now);
    expect(alerts.map((a) => a.message), [
      'Your plan will expire in 10 days. Renew soon!',
      'Wallet balance is low. Recharge the wallet ASAP.',
    ]);
  });

  test('low balance is under ₹500, on paid plans only', () {
    expect(_kinds(wallet: const WalletStatus(balance: 499.99), plan: const UserPlan(name: 'STANDARD')), [AccountAlertKind.lowBalance]);
    expect(_kinds(wallet: const WalletStatus(balance: 500), plan: const UserPlan(name: 'STANDARD')), isEmpty);
    expect(_kinds(wallet: const WalletStatus(balance: 10), plan: const UserPlan(name: 'Free Trial')), isEmpty);
    expect(_kinds(wallet: const WalletStatus(balance: 10)), isEmpty, reason: 'no plan loaded');
    expect(_kinds(plan: const UserPlan(name: 'STANDARD')), isEmpty, reason: 'balance unknown');
  });

  test('a locked account shows its reason instead of the low balance', () {
    final alerts = accountAlerts(
      wallet: const WalletStatus(balance: 10, locked: true, reason: 'pending invoice'),
      plan: const UserPlan(name: 'STANDARD'),
      now: _now,
    );
    expect(alerts.single.kind, AccountAlertKind.locked);
    expect(alerts.single.message, contains('pending invoice'));
  });

  test('plan expiry warns from 20 days down to 1', () {
    UserPlan ends(String day) => UserPlan(name: 'STANDARD', validity: day);
    expect(_kinds(plan: ends('2026-12-11')), [AccountAlertKind.planExpiry], reason: '20 days');
    expect(_kinds(plan: ends('2026-12-12')), isEmpty, reason: '21 days');
    expect(accountAlerts(plan: ends('2026-11-22'), now: _now).single.message, 'Your plan will expire in 1 day. Renew soon!');
    expect(_kinds(plan: ends('2026-11-21')), isEmpty, reason: 'ends today');
    expect(_kinds(plan: const UserPlan(name: 'STANDARD', validity: 'unlimited')), isEmpty);
    expect(_kinds(plan: const UserPlan(name: 'STANDARD', validity: '12')), isEmpty, reason: 'month count, not a date');
  });

  test('no expiry warning when the next plan is already lined up', () {
    const renewed = UserPlan(name: 'STANDARD', validity: '2026-12-01', nextPlan: {'name': 'STANDARD'});
    expect(_kinds(plan: renewed), isEmpty);
  });
}
