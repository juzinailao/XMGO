import 'package:flutter/material.dart';

import '../../api/xmly_profile.dart';
import 'logged_network_image.dart';

class AccountAvatar extends StatelessWidget {
  const AccountAvatar({required this.signedIn, this.profile, super.key});

  final bool signedIn;
  final PublicProfile? profile;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final name = profile?.nickname;
    final placeholder = name == null || name.isEmpty
        ? Icon(
            signedIn ? Icons.person_outline_rounded : Icons.graphic_eq_rounded,
          )
        : Text(
            name.characters.first,
            style: const TextStyle(fontWeight: FontWeight.w700),
          );
    final uri = profile?.avatarUrl;
    return CircleAvatar(
      backgroundColor: signedIn ? colors.surfaceContainerHigh : colors.primary,
      foregroundColor: signedIn ? colors.primary : colors.onPrimary,
      child: uri == null || !signedIn
          ? placeholder
          : ClipOval(
              child: SizedBox.expand(
                child: Image(
                  image: LoggedNetworkImage(uri.toString()),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Center(child: placeholder),
                ),
              ),
            ),
    );
  }
}
