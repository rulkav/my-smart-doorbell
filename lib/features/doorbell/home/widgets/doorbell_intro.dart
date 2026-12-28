import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/generated/locale_keys.g.dart';

class DoorbellIntro extends StatelessWidget {
  const DoorbellIntro({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        LocaleKeys.cameras_setup_title.tr(),
        style: const TextStyle(fontSize: 22),
      ),
      const SizedBox(height: 8),
      Text(LocaleKeys.cameras_setup_help.tr()),
    ],
  );
}
