import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

import 'application.dart';
import 'common/assets.dart';
import 'common/services/services.dart';
import 'common/widgets/widgets.dart';
import 'features/doorbell/notifications/ring_notifications.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await AppBootstrapper().bootstrap();

  runApp(
    EasyLocalization(
      supportedLocales: LocalizationService.supportedLocales,
      path: translationsFolderPath,
      fallbackLocale: LocalizationService.englishLocale,
      child: const GlobalBlocProvider(
        child: RepositoriesHolder(child: Application()),
      ),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) {
    RingNotifications.instance.start();
  });
}
