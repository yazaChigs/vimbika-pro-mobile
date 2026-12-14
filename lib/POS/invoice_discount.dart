import 'package:vimbika_pro/model/sale_item.dart';

/// Applies an additional discount proportionally to the current line totals.
bool applyInvoiceDiscount(List<SaleItem> items, double value,
    {required bool isPercentage, required double currencyRate}) {
  final total = items.fold<double>(0, (sum, item) => sum + item.total);
  if (!value.isFinite || value < 0 || !currencyRate.isFinite || currencyRate <= 0 ||
      !total.isFinite || total <= 0 || items.any((item) => !item.total.isFinite || item.total < 0)) {
    return false;
  }
  final discount = isPercentage ? total * value / 100 : value / currencyRate;
  if (!discount.isFinite || discount > total) return false;

  final fraction = discount / total;
  for (final item in items) {
    final reduction = item.total * fraction;
    item.discountAmount += reduction;
    item.total -= reduction;
    item.taxAmount *= 1 - fraction;
  }
  return true;
}