import 'package:material_ui/material_ui.dart';

import '../../../services/music/audius_account.dart';

class AudiusAccountAvatar extends StatelessWidget {
  const AudiusAccountAvatar({super.key, this.account, required this.size});

  final AudiusAccount? account;
  final double size;

  @override
  Widget build(BuildContext context) {
    final account = this.account;
    final logo = Image.asset(
      'assets/branding/audius_glyph_color.png',
      width: size,
      height: size,
      semanticLabel: 'Audius',
    );
    if (account == null) return logo;
    return ListenableBuilder(
      listenable: account,
      builder: (context, _) {
        final picture = account.user?.profilePicture;
        return Semantics(
          label: 'Audius',
          excludeSemantics: true,
          child: AudiusThumbnail(
            url: picture?.small ?? picture?.best,
            size: size,
            radius: size / 2,
            fallback: logo,
          ),
        );
      },
    );
  }
}

class AudiusThumbnail extends StatelessWidget {
  const AudiusThumbnail({
    super.key,
    required this.url,
    required this.fallback,
    this.size = 40,
    this.radius = 7,
  });

  final String? url;
  final Widget fallback;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(url ?? '');
    final placeholder = Center(child: fallback);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox.square(
        dimension: size,
        child: ColoredBox(
          color: Colors.white.withValues(alpha: 0.06),
          child: uri == null || uri.scheme != 'https' || uri.host.isEmpty
              ? placeholder
              : Image.network(
                  uri.removeFragment().toString(),
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                      .ceil(),
                  frameBuilder: (_, child, frame, loaded) =>
                      loaded || frame != null ? child : placeholder,
                  errorBuilder: (_, _, _) => placeholder,
                ),
        ),
      ),
    );
  }
}
