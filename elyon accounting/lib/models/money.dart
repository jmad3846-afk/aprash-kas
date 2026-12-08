enum Currency { syp, usd }

extension CurrencyCode on Currency {
  String get code => this == Currency.syp ? 'SYP' : 'USD';
  String get arabicName => this == Currency.syp ? 'ليرة سورية' : 'دولار أمريكي';
}

/// A monetary amount is always tagged with its original currency; the app
/// never combines Syrian pounds and US dollars into one balance.
class MoneyAmount {
  const MoneyAmount(this.value, this.currency);
  final double value;
  final Currency currency;
}
