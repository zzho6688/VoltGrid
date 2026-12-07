#!/usr/bin/env python3
"""
Generates VoltGrid.xcodeproj with 4 properly configured targets:
  1. VoltGrid-macOS         (macOS App + embedded macOS Widget)
  2. VoltGridWidgets-macOS  (macOS WidgetKit Extension)
  3. VoltGrid-iOS           (iOS/iPadOS App + embedded iOS Widget)
  4. VoltGridWidgets-iOS    (iOS/iPadOS WidgetKit Extension)

Designed to build cleanly with a Free Personal Team (or no paid developer account).
"""
import hashlib
import os
import pathlib
import textwrap

ROOT = pathlib.Path(__file__).resolve().parent.parent
PBX_DIR = ROOT / "VoltGrid.xcodeproj"
SCHEMES_DIR = PBX_DIR / "xcshareddata" / "xcschemes"

TEAM_ID = ""

def uid(seed: str) -> str:
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()

SHARED_COMMON_FILES = [
    "Shared/Models/BatteryDevice.swift",
    "Shared/Models/NotificationRule.swift",
    "Shared/Models/SyncConfig.swift",
    "Shared/Storage/SharedKeychainStore.swift",
    "Shared/Networking/LANDiscoveryClient.swift",
    "Shared/Networking/SyncEngine.swift",
    "Shared/Intents/VoltGridIntents.swift",
    "Shared/UI/Theme.swift",
]

APP_SHARED_FILES = SHARED_COMMON_FILES + [
    "Shared/Storage/HistoryStore.swift",
    "Shared/Collectors/CoreBluetoothCollector.swift",
    "Shared/Engine/NotificationEngine.swift",
    "Shared/Engine/BatteryHubManager.swift",
    "Shared/UI/DashboardView.swift",
    "Shared/UI/DeviceDetailView.swift",
    "Shared/UI/NotificationRulesView.swift",
    "Shared/UI/AddDeviceView.swift",
    "Shared/UI/SettingsView.swift",
]

MAC_APP_FILES = APP_SHARED_FILES + [
    "Shared/Networking/LANHubServer.swift",
    "Shared/Collectors/MacPowerCollector.swift",
    "Shared/Collectors/MacHIDCollector.swift",
    "Shared/Collectors/MacSPBluetoothCollector.swift",
    "Shared/Collectors/MacMobileDeviceCollector.swift",
    "macOS/VoltGridMacApp.swift",
    "macOS/MenuBarPopoverView.swift",
]

IOS_APP_FILES = APP_SHARED_FILES + [
    "Shared/Collectors/IOSBatteryCollector.swift",
    "iOS/VoltGridIOSApp.swift",
]

WIDGET_FILES = SHARED_COMMON_FILES + [
    "Widgets/WidgetDataLoader.swift",
    "Widgets/VoltGridWidgets.swift",
]

ASSET_CATALOG = "Shared/Assets.xcassets"

ALL_FILES = sorted(set(MAC_APP_FILES + IOS_APP_FILES + WIDGET_FILES + [
    ASSET_CATALOG,
    "macOS/Info.plist",
    "macOS/VoltGridMac.entitlements",
    "iOS/Info.plist",
    "iOS/VoltGridIOS.entitlements",
    "Widgets/Info-macOS.plist",
    "Widgets/Info-iOS.plist",
    "Widgets/WidgetsMac.entitlements",
    "Widgets/WidgetsIOS.entitlements",
]))

def file_type_for(path: str) -> str:
    if path.endswith(".swift"): return "sourcecode.swift"
    if path.endswith(".plist"): return "text.plist.xml"
    if path.endswith(".entitlements"): return "text.plist.entitlements"
    if path.endswith(".xcassets"): return "folder.assetcatalog"
    return "text"

def generate_pbxproj() -> str:
    file_refs = {}
    for p in ALL_FILES:
        file_refs[p] = uid(f"fileref:{p}")

    prod_refs = {
        "VoltGrid-macOS": uid("prod:VoltGrid-macOS"),
        "VoltGridWidgets-macOS": uid("prod:VoltGridWidgets-macOS"),
        "VoltGrid-iOS": uid("prod:VoltGrid-iOS"),
        "VoltGrid-iOS-Lite": uid("prod:VoltGrid-iOS-Lite"),
        "VoltGridWidgets-iOS": uid("prod:VoltGridWidgets-iOS"),
    }

    target_ids = {
        "VoltGrid-macOS": uid("target:VoltGrid-macOS"),
        "VoltGridWidgets-macOS": uid("target:VoltGridWidgets-macOS"),
        "VoltGrid-iOS": uid("target:VoltGrid-iOS"),
        "VoltGrid-iOS-Lite": uid("target:VoltGrid-iOS-Lite"),
        "VoltGridWidgets-iOS": uid("target:VoltGridWidgets-iOS"),
    }

    build_files = []  # (bf_id, file_ref_id, comment, settings_str)
    def add_bf(target: str, path: str, is_product=False, settings=""):
        bf_id = uid(f"bf:{target}:{path}")
        ref = prod_refs[path] if is_product else file_refs[path]
        build_files.append((bf_id, ref, os.path.basename(path), settings))
        return bf_id

    # Build phases per target
    target_sources = {
        "VoltGrid-macOS": [add_bf("VoltGrid-macOS", p) for p in MAC_APP_FILES],
        "VoltGridWidgets-macOS": [add_bf("VoltGridWidgets-macOS", p) for p in WIDGET_FILES],
        "VoltGrid-iOS": [add_bf("VoltGrid-iOS", p) for p in IOS_APP_FILES],
        "VoltGrid-iOS-Lite": [add_bf("VoltGrid-iOS-Lite", p) for p in IOS_APP_FILES],
        "VoltGridWidgets-iOS": [add_bf("VoltGridWidgets-iOS", p) for p in WIDGET_FILES],
    }

    target_resources = {
        "VoltGrid-macOS": [add_bf("VoltGrid-macOS-res", ASSET_CATALOG)],
        "VoltGridWidgets-macOS": [add_bf("VoltGridWidgets-macOS-res", ASSET_CATALOG)],
        "VoltGrid-iOS": [add_bf("VoltGrid-iOS-res", ASSET_CATALOG)],
        "VoltGrid-iOS-Lite": [add_bf("VoltGrid-iOS-Lite-res", ASSET_CATALOG)],
        "VoltGridWidgets-iOS": [add_bf("VoltGridWidgets-iOS-res", ASSET_CATALOG)],
    }

    embed_mac_widget_bf = add_bf("embed-mac", "VoltGridWidgets-macOS", is_product=True, settings="settings = {ATTRIBUTES = (RemoveHeadersOnCopy, ); }; ")
    embed_ios_widget_bf = add_bf("embed-ios", "VoltGridWidgets-iOS", is_product=True, settings="settings = {ATTRIBUTES = (RemoveHeadersOnCopy, ); }; ")

    # Group tree
    root_group_id = uid("group:root")
    products_group_id = uid("group:Products")
    folder_groups = {}
    for p in ALL_FILES:
        folder = os.path.dirname(p)
        folder_groups.setdefault(folder, []).append(file_refs[p])

    lines = []
    lines.append("// !$*UTF8*$!")
    lines.append("{")
    lines.append("\tarchiveVersion = 1;")
    lines.append("\tclasses = {};")
    lines.append("\tobjectVersion = 56;")
    lines.append("\tobjects = {")

    # PBXBuildFile
    lines.append("\n/* Begin PBXBuildFile section */")
    for bf_id, ref, name, settings in build_files:
        lines.append(f"\t\t{bf_id} /* {name} */ = {{isa = PBXBuildFile; fileRef = {ref} /* {name} */; {settings}}};")
    lines.append("/* End PBXBuildFile section */")

    # PBXContainerItemProxy & PBXTargetDependency
    proxy_mac_id = uid("proxy:mac-widget")
    proxy_ios_id = uid("proxy:ios-widget")
    dep_mac_id = uid("dep:mac-widget")
    dep_ios_id = uid("dep:ios-widget")
    project_id = uid("project:VoltGrid")

    lines.append("\n/* Begin PBXContainerItemProxy section */")
    lines.append(f"""\t\t{proxy_mac_id} = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {project_id};
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {target_ids["VoltGridWidgets-macOS"]};
\t\t\tremoteInfo = "VoltGridWidgets-macOS";
\t\t}};""")
    lines.append(f"""\t\t{proxy_ios_id} = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {project_id};
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {target_ids["VoltGridWidgets-iOS"]};
\t\t\tremoteInfo = "VoltGridWidgets-iOS";
\t\t}};""")
    lines.append("/* End PBXContainerItemProxy section */")

    # PBXCopyFilesBuildPhase (Embed Extensions)
    copy_mac_phase = uid("phase:copy-mac-widgets")
    copy_ios_phase = uid("phase:copy-ios-widgets")
    lines.append("\n/* Begin PBXCopyFilesBuildPhase section */")
    lines.append(f"""\t\t{copy_mac_phase} /* Embed Foundation Extensions */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "";
\t\t\tdstSubfolderSpec = 13;
\t\t\tfiles = (
\t\t\t\t{embed_mac_widget_bf},
\t\t\t);
\t\t\tname = "Embed Foundation Extensions";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};""")
    lines.append(f"""\t\t{copy_ios_phase} /* Embed Foundation Extensions */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "";
\t\t\tdstSubfolderSpec = 13;
\t\t\tfiles = (
\t\t\t\t{embed_ios_widget_bf},
\t\t\t);
\t\t\tname = "Embed Foundation Extensions";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};""")
    lines.append("/* End PBXCopyFilesBuildPhase section */")

    # PBXFileReference
    lines.append("\n/* Begin PBXFileReference section */")
    for p, fid in file_refs.items():
        ft = file_type_for(p)
        name = os.path.basename(p)
        lines.append(f'\t\t{fid} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ft}; name = "{name}"; path = "{p}"; sourceTree = "<group>"; }};')
    lines.append(f'\t\t{prod_refs["VoltGrid-macOS"]} /* VoltGrid.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "VoltGrid.app"; sourceTree = BUILT_PRODUCTS_DIR; }};')
    lines.append(f'\t\t{prod_refs["VoltGridWidgets-macOS"]} /* VoltGridWidgetsMac.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = "VoltGridWidgetsMac.appex"; sourceTree = BUILT_PRODUCTS_DIR; }};')
    lines.append(f'\t\t{prod_refs["VoltGrid-iOS"]} /* VoltGrid-iOS.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "VoltGrid-iOS.app"; sourceTree = BUILT_PRODUCTS_DIR; }};')
    lines.append(f'\t\t{prod_refs["VoltGrid-iOS-Lite"]} /* VoltGrid-iOS-Lite.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "VoltGrid-iOS-Lite.app"; sourceTree = BUILT_PRODUCTS_DIR; }};')
    lines.append(f'\t\t{prod_refs["VoltGridWidgets-iOS"]} /* VoltGridWidgetsIOS.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = "VoltGridWidgetsIOS.appex"; sourceTree = BUILT_PRODUCTS_DIR; }};')
    lines.append("/* End PBXFileReference section */")

    # PBXFrameworksBuildPhase (empty - Swift auto-links system frameworks + OTHER_LDFLAGS for sqlite3)
    lines.append("\n/* Begin PBXFrameworksBuildPhase section */")
    fw_phases = {}
    for t in target_ids:
        fw_id = uid(f"phase:fw:{t}")
        fw_phases[t] = fw_id
        lines.append(f"\t\t{fw_id} = {{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0; }};")
    lines.append("/* End PBXFrameworksBuildPhase section */")

    # PBXGroup
    lines.append("\n/* Begin PBXGroup section */")
    child_group_ids = []
    for folder in sorted(folder_groups.keys()):
        gid = uid(f"group:{folder}")
        child_group_ids.append(gid)
        children = ",\n\t\t\t\t".join(folder_groups[folder])
        lines.append(f"""\t\t{gid} /* {folder} */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{children},
\t\t\t);
\t\t\tname = "{folder}";
\t\t\tsourceTree = "<group>";
\t\t}};""")

    lines.append(f"""\t\t{products_group_id} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{prod_refs["VoltGrid-macOS"]},
\t\t\t\t{prod_refs["VoltGridWidgets-macOS"]},
\t\t\t\t{prod_refs["VoltGrid-iOS"]},
\t\t\t\t{prod_refs["VoltGrid-iOS-Lite"]},
\t\t\t\t{prod_refs["VoltGridWidgets-iOS"]},
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};""")

    root_children = ",\n\t\t\t\t".join(child_group_ids + [products_group_id])
    lines.append(f"""\t\t{root_group_id} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{root_children},
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};""")
    lines.append("/* End PBXGroup section */")

    # PBXSourcesBuildPhase & PBXResourcesBuildPhase
    src_phases = {}
    res_phases = {}
    lines.append("\n/* Begin PBXSourcesBuildPhase section */")
    for t, bfs in target_sources.items():
        pid = uid(f"phase:src:{t}")
        src_phases[t] = pid
        joined = ",\n\t\t\t\t".join(bfs)
        lines.append(f"""\t\t{pid} = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{joined},
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};""")
    lines.append("/* End PBXSourcesBuildPhase section */")

    lines.append("\n/* Begin PBXResourcesBuildPhase section */")
    for t, bfs in target_resources.items():
        pid = uid(f"phase:res:{t}")
        res_phases[t] = pid
        joined = ",\n\t\t\t\t".join(bfs)
        lines.append(f"""\t\t{pid} = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{joined},
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};""")
    lines.append("/* End PBXResourcesBuildPhase section */")

    # PBXTargetDependency
    lines.append("\n/* Begin PBXTargetDependency section */")
    lines.append(f"""\t\t{dep_mac_id} = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {target_ids["VoltGridWidgets-macOS"]};
\t\t\ttargetProxy = {proxy_mac_id};
\t\t}};""")
    lines.append(f"""\t\t{dep_ios_id} = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {target_ids["VoltGridWidgets-iOS"]};
\t\t\ttargetProxy = {proxy_ios_id};
\t\t}};""")
    lines.append("/* End PBXTargetDependency section */")

    # XCBuildConfiguration
    proj_cfg_debug = uid("cfg:proj:Debug")
    proj_cfg_release = uid("cfg:proj:Release")
    proj_cfg_list = uid("cfglist:proj")

    def cfg_block(cid: str, name: str, settings: dict) -> str:
        items = []
        for k, v in sorted(settings.items()):
            if isinstance(v, list):
                arr = ", ".join(f'"{x}"' for x in v)
                items.append(f'\t\t\t\t{k} = ({arr});')
            else:
                items.append(f'\t\t\t\t{k} = "{v}";')
        body = "\n".join(items)
        return f"""\t\t{cid} /* {name} */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{body}
\t\t\t}};
\t\t\tname = {name};
\t\t}};"""

    common_proj = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "DEVELOPMENT_TEAM": TEAM_ID,
        "CODE_SIGN_STYLE": "Automatic",
        "SWIFT_VERSION": "5.0",
        "SWIFT_STRICT_CONCURRENCY": "minimal",
        "MARKETING_VERSION": "1.0.0",
        "CURRENT_PROJECT_VERSION": "1",
        "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    }

    target_cfgs = {
        "VoltGrid-macOS": {
            "SDKROOT": "macosx",
            "MACOSX_DEPLOYMENT_TARGET": "14.0",
            "PRODUCT_NAME": "VoltGrid",
            "PRODUCT_BUNDLE_IDENTIFIER": "com.voltgrid.mac",
            "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
            "INFOPLIST_FILE": "macOS/Info.plist",
            "CODE_SIGN_ENTITLEMENTS": "macOS/VoltGridMac.entitlements",
            "CODE_SIGN_STYLE": "Manual",
            "CODE_SIGN_IDENTITY": "Apple Development",
            "PROVISIONING_PROFILE_SPECIFIER": "",
            "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks"],
            "OTHER_LDFLAGS": ["-lsqlite3"],
            "COMBINE_HIDPI_IMAGES": "YES",
            "ENABLE_HARDENED_RUNTIME": "NO",
        },
        "VoltGridWidgets-macOS": {
            "SDKROOT": "macosx",
            "MACOSX_DEPLOYMENT_TARGET": "14.0",
            "PRODUCT_NAME": "VoltGridWidgetsMac",
            "PRODUCT_BUNDLE_IDENTIFIER": "com.voltgrid.mac.widgets",
            "INFOPLIST_FILE": "Widgets/Info-macOS.plist",
            "CODE_SIGN_ENTITLEMENTS": "Widgets/WidgetsMac.entitlements",
            "CODE_SIGN_STYLE": "Manual",
            "CODE_SIGN_IDENTITY": "Apple Development",
            "PROVISIONING_PROFILE_SPECIFIER": "",
            "SKIP_INSTALL": "YES",
            "APPLICATION_EXTENSION_API_ONLY": "YES",
            "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks", "@executable_path/../../../../Frameworks"],
        },
        "VoltGrid-iOS": {
            "SDKROOT": "iphoneos",
            "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
            "TARGETED_DEVICE_FAMILY": "1,2",
            "PRODUCT_NAME": "VoltGrid-iOS",
            "PRODUCT_BUNDLE_IDENTIFIER": "com.voltgrid.ios",
            "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
            "INFOPLIST_FILE": "iOS/Info.plist",
            "CODE_SIGN_ENTITLEMENTS": "iOS/VoltGridIOS.entitlements",
            "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
            "OTHER_LDFLAGS": ["-lsqlite3"],
        },
        "VoltGrid-iOS-Lite": {
            "SDKROOT": "iphoneos",
            "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
            "TARGETED_DEVICE_FAMILY": "1,2",
            "PRODUCT_NAME": "VoltGrid-iOS-Lite",
            "PRODUCT_BUNDLE_IDENTIFIER": "com.voltgrid.ios",
            "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
            "INFOPLIST_FILE": "iOS/Info.plist",
            "CODE_SIGN_ENTITLEMENTS": "iOS/VoltGridIOS.entitlements",
            "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
            "OTHER_LDFLAGS": ["-lsqlite3"],
        },
        "VoltGridWidgets-iOS": {
            "SDKROOT": "iphoneos",
            "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
            "TARGETED_DEVICE_FAMILY": "1,2",
            "PRODUCT_NAME": "VoltGridWidgetsIOS",
            "PRODUCT_BUNDLE_IDENTIFIER": "com.voltgrid.ios.widgets",
            "INFOPLIST_FILE": "Widgets/Info-iOS.plist",
            "CODE_SIGN_ENTITLEMENTS": "Widgets/WidgetsIOS.entitlements",
            "SKIP_INSTALL": "YES",
            "APPLICATION_EXTENSION_API_ONLY": "YES",
            "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@executable_path/../../Frameworks"],
        },
    }

    lines.append("\n/* Begin XCBuildConfiguration section */")
    proj_debug = dict(common_proj, SWIFT_OPTIMIZATION_LEVEL="-Onone", DEBUG_INFORMATION_FORMAT="dwarf")
    proj_release = dict(common_proj, SWIFT_OPTIMIZATION_LEVEL="-O", DEBUG_INFORMATION_FORMAT="dwarf-with-dsym")
    lines.append(cfg_block(proj_cfg_debug, "Debug", proj_debug))
    lines.append(cfg_block(proj_cfg_release, "Release", proj_release))

    target_cfg_lists = {}
    for t, base in target_cfgs.items():
        d_id = uid(f"cfg:{t}:Debug")
        r_id = uid(f"cfg:{t}:Release")
        cl_id = uid(f"cfglist:{t}")
        target_cfg_lists[t] = (cl_id, d_id, r_id)
        lines.append(cfg_block(d_id, "Debug", base))
        lines.append(cfg_block(r_id, "Release", base))
    lines.append("/* End XCBuildConfiguration section */")

    # XCConfigurationList
    lines.append("\n/* Begin XCConfigurationList section */")
    lines.append(f"""\t\t{proj_cfg_list} = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{proj_cfg_debug},
\t\t\t\t{proj_cfg_release},
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};""")
    for t, (cl_id, d_id, r_id) in target_cfg_lists.items():
        lines.append(f"""\t\t{cl_id} = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{d_id},
\t\t\t\t{r_id},
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};""")
    lines.append("/* End XCConfigurationList section */")

    # PBXNativeTarget
    lines.append("\n/* Begin PBXNativeTarget section */")
    target_specs = [
        ("VoltGrid-macOS", "VoltGrid", "com.apple.product-type.application", [src_phases["VoltGrid-macOS"], fw_phases["VoltGrid-macOS"], res_phases["VoltGrid-macOS"], copy_mac_phase], [dep_mac_id]),
        ("VoltGridWidgets-macOS", "VoltGridWidgetsMac", "com.apple.product-type.app-extension", [src_phases["VoltGridWidgets-macOS"], fw_phases["VoltGridWidgets-macOS"], res_phases["VoltGridWidgets-macOS"]], []),
        ("VoltGrid-iOS", "VoltGrid-iOS", "com.apple.product-type.application", [src_phases["VoltGrid-iOS"], fw_phases["VoltGrid-iOS"], res_phases["VoltGrid-iOS"], copy_ios_phase], [dep_ios_id]),
        ("VoltGrid-iOS-Lite", "VoltGrid-iOS-Lite", "com.apple.product-type.application", [src_phases["VoltGrid-iOS-Lite"], fw_phases["VoltGrid-iOS-Lite"], res_phases["VoltGrid-iOS-Lite"]], []),
        ("VoltGridWidgets-iOS", "VoltGridWidgetsIOS", "com.apple.product-type.app-extension", [src_phases["VoltGridWidgets-iOS"], fw_phases["VoltGridWidgets-iOS"], res_phases["VoltGridWidgets-iOS"]], []),
    ]
    for tname, pname, ptype, phases, deps in target_specs:
        cl_id = target_cfg_lists[tname][0]
        ph_str = ",\n\t\t\t\t".join(phases)
        dep_str = ",\n\t\t\t\t".join(deps)
        lines.append(f"""\t\t{target_ids[tname]} /* {tname} */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cl_id};
\t\t\tbuildPhases = (
\t\t\t\t{ph_str},
\t\t\t);
\t\t\tbuildRules = ();
\t\t\tdependencies = (
\t\t\t\t{dep_str}
\t\t\t);
\t\t\tname = "{tname}";
\t\t\tproductName = "{pname}";
\t\t\tproductReference = {prod_refs[tname]};
\t\t\tproductType = "{ptype}";
\t\t}};""")
    lines.append("/* End PBXNativeTarget section */")

    # PBXProject
    lines.append("\n/* Begin PBXProject section */")
    tlist = ",\n\t\t\t\t".join(target_ids.values())
    lines.append(f"""\t\t{project_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{target_ids["VoltGrid-macOS"]} = {{ ProvisioningStyle = Automatic; }};
\t\t\t\t\t{target_ids["VoltGridWidgets-macOS"]} = {{ ProvisioningStyle = Automatic; }};
\t\t\t\t\t{target_ids["VoltGrid-iOS"]} = {{ ProvisioningStyle = Automatic; }};
\t\t\t\t\t{target_ids["VoltGrid-iOS-Lite"]} = {{ ProvisioningStyle = Automatic; }};
\t\t\t\t\t{target_ids["VoltGridWidgets-iOS"]} = {{ ProvisioningStyle = Automatic; }};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {proj_cfg_list};
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = "zh-Hans";
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = ("zh-Hans", en, Base);
\t\t\tmainGroup = {root_group_id};
\t\t\tproductRefGroup = {products_group_id};
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{tlist},
\t\t\t);
\t\t}};""")
    lines.append("/* End PBXProject section */")

    lines.append("\t};")
    lines.append(f"\trootObject = {project_id};")
    lines.append("}")
    return "\n".join(lines) + "\n"

def write_scheme(name: str, target_name: str, product_file: str):
    tid = uid(f"target:{target_name}")
    xml = textwrap.dedent(f"""\
    <?xml version="1.0" encoding="UTF-8"?>
    <Scheme LastUpgradeVersion="1600" version="1.7">
       <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
          <BuildActionEntries>
             <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
                <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tid}" BuildableName="{product_file}" BlueprintName="{target_name}" ReferencedContainer="container:VoltGrid.xcodeproj"/>
             </BuildActionEntry>
          </BuildActionEntries>
       </BuildAction>
       <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
          <BuildableProductRunnable runnableDebuggingMode="0">
             <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tid}" BuildableName="{product_file}" BlueprintName="{target_name}" ReferencedContainer="container:VoltGrid.xcodeproj"/>
          </BuildableProductRunnable>
       </LaunchAction>
       <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
    </Scheme>
    """)
    (SCHEMES_DIR / f"{name}.xcscheme").write_text(xml, encoding="utf-8")

def main():
    PBX_DIR.mkdir(parents=True, exist_ok=True)
    SCHEMES_DIR.mkdir(parents=True, exist_ok=True)
    (PBX_DIR / "project.pbxproj").write_text(generate_pbxproj(), encoding="utf-8")
    write_scheme("VoltGrid-macOS", "VoltGrid-macOS", "VoltGrid.app")
    write_scheme("VoltGrid-iOS", "VoltGrid-iOS", "VoltGrid-iOS.app")
    write_scheme("VoltGrid-iOS-Lite", "VoltGrid-iOS-Lite", "VoltGrid-iOS-Lite.app")
    print("Generated:", PBX_DIR)

if __name__ == "__main__":
    main()
