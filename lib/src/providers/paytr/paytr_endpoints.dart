/// PayTR API endpoint sabitleri
class PayTREndpoints {
  PayTREndpoints._();

  /// Endpoint `baseUrl`: https://www.paytr.com.
  static const String baseUrl = 'https://www.paytr.com';

  /// Endpoint `directPayment`: /odeme.
  static const String directPayment = '/odeme';

  /// Endpoint `iframeToken`: /odeme/api/get-token.
  static const String iframeToken = '/odeme/api/get-token';

  /// Endpoint `installmentRates`: /odeme/taksit-oranlari.
  static const String installmentRates = '/odeme/taksit-oranlari';

  /// Endpoint `binLookup`: /odeme/api/bin-detail.
  static const String binLookup = '/odeme/api/bin-detail';

  /// Endpoint `refund`: /odeme/iade.
  static const String refund = '/odeme/iade';

  /// Card Storage API list: /odeme/capi/list.
  static const String capiList = '/odeme/capi/list';

  /// Card Storage API delete: /odeme/capi/delete.
  static const String capiDelete = '/odeme/capi/delete';

  /// Endpoint `statusQuery`: /odeme/durum-sorgu.
  static const String statusQuery = '/odeme/durum-sorgu';
}
