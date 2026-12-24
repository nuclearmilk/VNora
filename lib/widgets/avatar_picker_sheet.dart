import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../core/providers/theme_provider.dart';

/// Displays either the user's custom local avatar image (with zero synchronous
/// `existsSync()` in `build()`) or a gradient initial letter circle.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    super.key,
    required this.initial,
    this.customAvatarPath,
    this.size = 68,
    this.onTap,
    this.showEditBadge = false,
  });

  final String initial;
  final String? customAvatarPath;
  final double size;
  final VoidCallback? onTap;
  final bool showEditBadge;

  Widget _buildFallbackLetter(ColorScheme scheme) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primary,
            Color.lerp(scheme.primary, const Color(0xFF6366F1), 0.5)!,
          ],
        ),
      ),
      child: Text(
        initial,
        style: TextStyle(
          fontSize: size * 0.41,
          fontWeight: FontWeight.w800,
          color: scheme.onPrimary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final path = customAvatarPath;
    final hasPath = path != null && path.isNotEmpty;

    Widget circle = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: scheme.primary.withValues(alpha: 0.45),
          width: 1.5,
        ),
      ),
      child: ClipOval(
        child: hasPath
            ? Image.file(
                File(path),
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => _buildFallbackLetter(scheme),
              )
            : _buildFallbackLetter(scheme),
      ),
    );

    if (showEditBadge) {
      circle = Stack(
        clipBehavior: Clip.none,
        children: [
          circle,
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.surface, width: 2),
              ),
              child: Icon(
                Icons.camera_alt_rounded,
                size: 13,
                color: scheme.onPrimary,
              ),
            ),
          ),
        ],
      );
    }

    if (onTap == null) return circle;
    return GestureDetector(
      onTap: onTap,
      child: circle,
    );
  }
}

/// Opens a modal bottom sheet allowing the user to pick a local avatar image,
/// reset to the default letter avatar, or toggle avatar visibility.
Future<void> showAvatarOptionsSheet(BuildContext context, WidgetRef ref) async {
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    builder: (sheetCtx) => Consumer(
      builder: (ctx, sheetRef, _) {
        final slice = sheetRef.watch(
          themeNotifierProvider.select(
            (s) => (
              customAvatarPath: s.customAvatarPath,
              showAvatar: s.showAvatar,
            ),
          ),
        );
        final hasCustom = slice.customAvatarPath != null &&
            slice.customAvatarPath!.isNotEmpty;

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: Theme.of(ctx)
                      .colorScheme
                      .onSurfaceVariant
                      .withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('从相册选择本地头像'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  await pickAndSaveAvatar(context, ref);
                },
              ),
              if (hasCustom)
                ListTile(
                  leading: const Icon(Icons.restore_rounded),
                  title: const Text('恢复默认文字头像'),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    await ref
                        .read(themeNotifierProvider.notifier)
                        .clearCustomAvatar();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已恢复默认头像')),
                      );
                    }
                  },
                ),
              SwitchListTile(
                secondary: Icon(
                  slice.showAvatar
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                title: const Text('在「我的」页面显示头像'),
                value: slice.showAvatar,
                onChanged: (v) {
                  ref.read(themeNotifierProvider.notifier).setShowAvatar(v);
                },
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Launches the gallery picker and saves the picked avatar image at full quality.
Future<void> pickAndSaveAvatar(BuildContext context, WidgetRef ref) async {
  final picker = ImagePicker();
  try {
    final xFile = await picker.pickImage(
      source: ImageSource.gallery,
    );
    if (xFile == null) return;
    await ref
        .read(themeNotifierProvider.notifier)
        .setCustomAvatar(File(xFile.path));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已更新本地头像')),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('选择头像失败: $e')),
      );
    }
  }
}
