import 'package:flutter/material.dart';
import 'package:universal_video_downloader_mobile/ui/core/studio_theme.dart';
import 'package:universal_video_downloader_mobile/ui/view_models/universal_downloader_view_model.dart';
import 'package:universal_video_downloader_mobile/ui/views/universal_home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const UniversalVideoDownloaderApp());
}

class UniversalVideoDownloaderApp extends StatefulWidget {
  const UniversalVideoDownloaderApp({
    super.key,
    this.viewModel,
    this.enableLaunchSideEffects = true,
  });

  final UniversalDownloaderViewModel? viewModel;
  final bool enableLaunchSideEffects;

  @override
  State<UniversalVideoDownloaderApp> createState() =>
      _UniversalVideoDownloaderAppState();
}

class _UniversalVideoDownloaderAppState
    extends State<UniversalVideoDownloaderApp> {
  late final UniversalDownloaderViewModel _viewModel;

  @override
  void initState() {
    super.initState();
    _viewModel = widget.viewModel ?? UniversalDownloaderViewModel();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _viewModel,
      builder: (context, _) {
        final isDark = _viewModel.isDarkMode;
        return MaterialApp(
          title: 'SP Video Downloader',
          debugShowCheckedModeBanner: false,
          themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
          theme: StudioTheme.lightTheme,
          darkTheme: StudioTheme.darkTheme,
          home: UniversalHomeScreen(
            viewModel: _viewModel,
            enableLaunchSideEffects: widget.enableLaunchSideEffects,
          ),
        );
      },
    );
  }
}
