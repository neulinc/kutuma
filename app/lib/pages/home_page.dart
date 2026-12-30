// Modified by Neulinc
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/init.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/neusend/pages/pc_setup_page.dart';
import 'package:localsend_app/neusend/widgets/neusend_bottom_bar.dart';
import 'package:localsend_app/neusend/widgets/neusend_sidebar.dart';
import 'package:localsend_app/pages/about/about_page.dart';
import 'package:localsend_app/pages/home_page_controller.dart';
import 'package:localsend_app/pages/receive_history_page.dart';
import 'package:localsend_app/pages/tabs/receive_tab.dart';
import 'package:localsend_app/pages/tabs/send_tab.dart';
import 'package:localsend_app/pages/tabs/settings_tab.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/util/native/cross_file_converters.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/responsive_builder.dart';
import 'package:localsend_app/widget/tv_side_menu_focus.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// The declaration order is the order in the sidebar.
enum HomeTab {
  send(Icons.arrow_upward),
  receive(Icons.arrow_downward),
  pcSetup(Icons.desktop_windows_outlined),
  history(Icons.schedule),
  settings(Icons.menu),
  about(Icons.info_outline)
  ;

  const HomeTab(this.icon);

  final IconData icon;

  /// The tabs shown on this platform, in the order of the sidebar and of the pages.
  static List<HomeTab> get visible => [
    for (final tab in HomeTab.values)
      if (tab != HomeTab.pcSetup || checkPlatform([TargetPlatform.windows])) tab,
  ];

  String get label {
    switch (this) {
      case HomeTab.send:
        return t.sendTab.title;
      case HomeTab.receive:
        return t.receiveTab.title;
      case HomeTab.pcSetup:
        return t.neusend.pcSetup;
      case HomeTab.history:
        return t.receiveHistoryPage.title;
      case HomeTab.settings:
        return t.settingsTab.title;
      case HomeTab.about:
        return t.neusend.about;
    }
  }

  Widget get page {
    return switch (this) {
      HomeTab.send => const SendTab(),
      HomeTab.receive => const ReceiveTab(),
      HomeTab.pcSetup => const PcSetupPage(),
      HomeTab.history => const ReceiveHistoryPage(),
      HomeTab.settings => const SettingsTab(),
      HomeTab.about => const AboutPage(),
    };
  }
}

class HomePage extends StatefulWidget {
  final HomeTab initialTab;

  /// It is important for the initializing step
  /// because the first init clears the cache
  final bool appStart;

  const HomePage({
    required this.initialTab,
    required this.appStart,
    super.key,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with Refena {
  bool _dragAndDropIndicator = false;

  @override
  void initState() {
    super.initState();

    ensureRef((ref) async {
      ref.redux(homePageControllerProvider).dispatch(ChangeTabAction(widget.initialTab));
      await postInit(context, ref, widget.appStart);
    });
  }

  @override
  Widget build(BuildContext context) {
    Translations.of(context); // rebuild on locale change
    final vm = context.watch(homePageControllerProvider);
    final tabs = HomeTab.visible;
    final selectedIndex = tabs.indexOf(vm.currentTab);

    return DropTarget(
      onDragEntered: (_) {
        setState(() {
          _dragAndDropIndicator = true;
        });
      },
      onDragExited: (_) {
        setState(() {
          _dragAndDropIndicator = false;
        });
      },
      onDragDone: (event) async {
        // the drop may contain a mix of files and directories
        final droppedDirectories = event.files.where((file) => Directory(file.path).existsSync()).toList();
        final droppedFiles = event.files.where((file) => !Directory(file.path).existsSync()).toList();

        for (final directory in droppedDirectories) {
          await ref.redux(selectedSendingFilesProvider).dispatchAsync(AddDirectoryAction(directory.path));
        }

        if (droppedFiles.isNotEmpty) {
          await ref
              .redux(selectedSendingFilesProvider)
              .dispatchAsync(
                AddFilesAction(
                  files: droppedFiles,
                  converter: CrossFileConverters.convertXFile,
                ),
              );
        }
        vm.changeTab(HomeTab.send);
      },
      child: ResponsiveBuilder(
        builder: (sizingInformation) {
          return Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: TvSideMenuFocus(
                    selectedIndex: selectedIndex,
                    menu: sizingInformation.isMobile
                        ? null
                        : NeuSendSidebar(
                            tabs: tabs,
                            selected: vm.currentTab,
                            onSelected: vm.changeTab,
                            compact: !sizingInformation.isDesktop,
                            // The initial tab, not the current one: the tab is only set after the first frame.
                            autofocusTab: widget.initialTab,
                          ),
                    page: SafeArea(
                      left: sizingInformation.isMobile,
                      child: Stack(
                        children: [
                          PageView(
                            controller: vm.controller,
                            physics: const NeverScrollableScrollPhysics(),
                            children: [for (final tab in tabs) tab.page],
                          ),
                          if (_dragAndDropIndicator)
                            Container(
                              width: double.infinity,
                              decoration: BoxDecoration(
                                color: Theme.of(context).scaffoldBackgroundColor,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.file_download, size: 128),
                                  const SizedBox(height: 30),
                                  Text(t.sendTab.placeItems, style: Theme.of(context).textTheme.titleLarge),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                SafeArea(top: false, bottom: false, child: const NeuSendBottomBar()),
              ],
            ),
            bottomNavigationBar: sizingInformation.isMobile
                ? NavigationBar(
                    selectedIndex: selectedIndex,
                    onDestinationSelected: (index) => vm.changeTab(tabs[index]),
                    destinations: tabs.map((tab) {
                      return NavigationDestination(icon: Icon(tab.icon), label: tab.label);
                    }).toList(),
                  )
                : null,
          );
        },
      ),
    );
  }
}
