import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_battery.dart';
import 'package:my_smart_door_bell/generated/locale_keys.g.dart';

class LiveHeader extends StatelessWidget {
  const LiveHeader({
    required this.cameraName,
    required this.battery,
    required this.signalDbm,
    required this.downKbps,
    required this.upKbps,
    required this.hasVideo,
    required this.onBack,
    required this.compact,
  });

  final String cameraName;
  final AiwitBattery? battery;
  final int? signalDbm;
  final int downKbps;
  final int upKbps;
  final bool hasVideo;
  final VoidCallback? onBack;
  final bool compact;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          LiveCircleButton(
            icon: Icons.arrow_back_ios_new,
            onPressed: onBack,
            color: const Color(0xff3f63f1),
          ),
          Expanded(
            child: Text(
              cameraName,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 22 : 26,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 52),
        ],
      ),
      SizedBox(height: compact ? 14 : 24),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.circle,
                      color: hasVideo ? const Color(0xff29c951) : Colors.grey,
                      size: 22,
                    ),
                    const SizedBox(width: 14),
                    const Icon(Icons.wifi, color: Colors.white, size: 28),
                    const SizedBox(width: 6),
                    Text(
                      signalDbm == null ? '--dBm' : '${signalDbm}dBm',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: compact ? 17 : 20,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: compact ? 4 : 8),
                Wrap(
                  spacing: 8,
                  children: [
                    Text(
                      '${upKbps}KB/S↑',
                      style: TextStyle(
                        color: Color(0xff3867ff),
                        fontSize: compact ? 17 : 20,
                      ),
                    ),
                    Text(
                      '↓ ${downKbps}KB/S',
                      style: TextStyle(
                        color: Color(0xff38d765),
                        fontSize: compact ? 17 : 20,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (battery != null) ...[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      battery!.isCharging
                          ? Icons.battery_charging_full
                          : Icons.battery_5_bar,
                      color: Colors.white,
                      size: 30,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${battery!.percent}%',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: compact ? 17 : 20,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: compact ? 8 : 12),
              ],
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LiveOutlinedBadge(text: 'FHD'),
                  SizedBox(width: 12),
                  Icon(Icons.videocam, color: Colors.white, size: 30),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

class LiveControls extends StatelessWidget {
  const LiveControls({
    required this.cameraAudioBlocked,
    required this.talkEnabled,
    required this.compact,
    required this.onScreenshot,
    required this.onAudioBlock,
    required this.onFullscreen,
    required this.onTalk,
  });

  final bool cameraAudioBlocked;
  final bool talkEnabled;
  final bool compact;
  final VoidCallback onScreenshot;
  final VoidCallback onAudioBlock;
  final VoidCallback onFullscreen;
  final VoidCallback onTalk;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Expanded(
            child: LiveActionButton(
              icon: Icons.add_photo_alternate_outlined,
              label: LocaleKeys.cameras_screenshot.tr(),
              compact: compact,
              onPressed: onScreenshot,
            ),
          ),
          Expanded(
            child: LiveActionButton(
              icon: cameraAudioBlocked ? Icons.volume_off : Icons.volume_up,
              label: LocaleKeys.cameras_camera_audio.tr(),
              compact: compact,
              selected: !cameraAudioBlocked,
              onPressed: onAudioBlock,
            ),
          ),
          Expanded(
            child: LiveActionButton(
              icon: Icons.fullscreen,
              label: LocaleKeys.cameras_fullscreen.tr(),
              compact: compact,
              onPressed: onFullscreen,
            ),
          ),
        ],
      ),
      SizedBox(height: compact ? 24 : 56),
      GestureDetector(
        onTap: onTalk,
        child: Container(
          width: compact ? 96 : 124,
          height: compact ? 96 : 124,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Color(0xff69717a),
          ),
          child: Icon(
            talkEnabled ? Icons.mic : Icons.mic_none,
            color: talkEnabled ? const Color(0xff38d765) : Colors.white,
            size: compact ? 54 : 70,
          ),
        ),
      ),
    ],
  );
}

class LiveActionButton extends StatelessWidget {
  const LiveActionButton({
    required this.icon,
    required this.label,
    required this.compact,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final bool compact;
  final VoidCallback onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      LiveCircleButton(
        icon: icon,
        onPressed: onPressed,
        size: compact ? 74 : 92,
        iconSize: compact ? 38 : 48,
        color: selected ? const Color(0xff3f63f1) : const Color(0xff3a3a40),
      ),
      SizedBox(height: compact ? 8 : 14),
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.white, fontSize: compact ? 16 : 20),
      ),
    ],
  );
}

class LiveCircleButton extends StatelessWidget {
  const LiveCircleButton({
    required this.icon,
    required this.onPressed,
    required this.color,
    this.size = 52,
    this.iconSize = 30,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final Color color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: IconButton.filled(
      style: IconButton.styleFrom(backgroundColor: color),
      onPressed: onPressed,
      icon: Icon(icon, color: Colors.white, size: iconSize),
    ),
  );
}

class LiveOutlinedBadge extends StatelessWidget {
  const LiveOutlinedBadge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: Colors.white, width: 2),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 17, height: 1),
      ),
    ),
  );
}
