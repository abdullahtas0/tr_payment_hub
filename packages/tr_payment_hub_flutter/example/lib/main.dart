import 'package:material_ui/material_ui.dart';

import 'shop_api.dart';
import 'shop_app.dart';

/// URL of the shop backend (example/server). The Android emulator reaches
/// the host machine at 10.0.2.2:
///
///   flutter run --dart-define=SHOP_URL=http://10.0.2.2:8080/
const _shopUrl = String.fromEnvironment(
  'SHOP_URL',
  defaultValue: 'http://localhost:8080/',
);

void main() => runApp(ShopApp(api: ShopApi(Uri.parse(_shopUrl))));
