#!/usr/bin/env python3
"""Generuje minimalny projekt Xcode (aplikacja iOS + pakiety Swift) bez XcodeGen.
Homebrew nie wspiera już Maców z Intelem, więc plik projektu tworzymy sami i trzymamy w repo.
Użycie: python3 tools/gen_xcodeproj.py <spec.json>
"""
import hashlib, json, os, sys

def gen(spec):
    name, bundle = spec["name"], spec["bundle_id"]
    files = spec["sources"]
    pkgs = spec["packages"]  # [{url, min, products:[...]}]
    def i(s): return hashlib.md5((name + s).encode()).hexdigest()[:24].upper()
    I = lambda k: i(k)
    prods = [(p["url"], pr) for p in pkgs for pr in p["products"]]
    o = []
    o.append("/* Begin PBXBuildFile section */")
    for f in files:
        o.append(f'\t\t{I("bf"+f)} /* {f} in Sources */ = {{isa = PBXBuildFile; fileRef = {I("fr"+f)} /* {f} */; }};')
    for url, pr in prods:
        o.append(f'\t\t{I("pbf"+pr)} /* {pr} in Frameworks */ = {{isa = PBXBuildFile; productRef = {I("pd"+pr)} /* {pr} */; }};')
    o.append("/* End PBXBuildFile section */\n")
    o.append("/* Begin PBXFileReference section */")
    o.append(f'\t\t{I("app")} /* {name}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {name}.app; sourceTree = BUILT_PRODUCTS_DIR; }};')
    for f in files:
        o.append(f'\t\t{I("fr"+f)} /* {f} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {f}; sourceTree = "<group>"; }};')
    o.append("/* End PBXFileReference section */\n")
    o.append("/* Begin PBXFrameworksBuildPhase section */")
    o.append(f'\t\t{I("fw")} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n' + "".join(f'\t\t\t\t{I("pbf"+pr)} /* {pr} in Frameworks */,\n' for _, pr in prods) + '\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};')
    o.append("/* End PBXFrameworksBuildPhase section */\n")
    o.append("/* Begin PBXGroup section */")
    o.append(f'\t\t{I("main")} = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t{I("src")} /* Sources */,\n\t\t\t\t{I("prod")} /* Products */,\n\t\t\t);\n\t\t\tsourceTree = "<group>";\n\t\t}};')
    o.append(f'\t\t{I("src")} /* Sources */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n' + "".join(f'\t\t\t\t{I("fr"+f)} /* {f} */,\n' for f in files) + '\t\t\t);\n\t\t\tpath = Sources;\n\t\t\tsourceTree = "<group>";\n\t\t};')
    o.append(f'\t\t{I("prod")} /* Products */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t{I("app")} /* {name}.app */,\n\t\t\t);\n\t\t\tname = Products;\n\t\t\tsourceTree = "<group>";\n\t\t}};')
    o.append("/* End PBXGroup section */\n")
    o.append("/* Begin PBXNativeTarget section */")
    o.append(f'''\t\t{I("tgt")} /* {name} */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {I("tcl")};
\t\t\tbuildPhases = (
\t\t\t\t{I("srcph")} /* Sources */,
\t\t\t\t{I("fw")} /* Frameworks */,
\t\t\t\t{I("res")} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = {name};
\t\t\tpackageProductDependencies = (
''' + "".join(f'\t\t\t\t{I("pd"+pr)} /* {pr} */,\n' for _, pr in prods) + f'''\t\t\t);
\t\t\tproductName = {name};
\t\t\tproductReference = {I("app")} /* {name}.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};''')
    o.append("/* End PBXNativeTarget section */\n")
    o.append("/* Begin PBXProject section */")
    o.append(f'''\t\t{I("proj")} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 2650;
\t\t\t\tLastUpgradeCheck = 2650;
\t\t\t}};
\t\t\tbuildConfigurationList = {I("pcl")};
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = pl;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\tpl,
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {I("main")};
\t\t\tpackageReferences = (
''' + "".join(f'\t\t\t\t{I("pr"+p["url"])},\n' for p in pkgs) + f'''\t\t\t);
\t\t\tproductRefGroup = {I("prod")} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{I("tgt")} /* {name} */,
\t\t\t);
\t\t}};''')
    o.append("/* End PBXProject section */\n")
    o.append("/* Begin PBXResourcesBuildPhase section */")
    o.append(f'\t\t{I("res")} /* Resources */ = {{\n\t\t\tisa = PBXResourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};')
    o.append("/* End PBXResourcesBuildPhase section */\n")
    o.append("/* Begin PBXSourcesBuildPhase section */")
    o.append(f'\t\t{I("srcph")} /* Sources */ = {{\n\t\t\tisa = PBXSourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n' + "".join(f'\t\t\t\t{I("bf"+f)} /* {f} in Sources */,\n' for f in files) + '\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};')
    o.append("/* End PBXSourcesBuildPhase section */\n")
    common = ("\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;\n\t\t\t\tCLANG_ENABLE_MODULES = YES;\n\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;\n"
              f"\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = {spec.get('ios','17.0')};\n\t\t\t\tSDKROOT = iphoneos;\n\t\t\t\tSWIFT_VERSION = 5.0;\n")
    infoline = f'\t\t\t\tINFOPLIST_FILE = {spec["info_plist"]};\n' if spec.get("info_plist") else ''
    def tgt():
        return (f'\t\t\t\tCODE_SIGN_STYLE = Automatic;\n\t\t\t\tCURRENT_PROJECT_VERSION = 1;\n\t\t\t\tGENERATE_INFOPLIST_FILE = YES;\n'
                f'\t\t\t\tINFOPLIST_KEY_CFBundleDisplayName = "{spec["display_name"]}";\n'
                '\t\t\t\tINFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;\n\t\t\t\tINFOPLIST_KEY_UILaunchScreen_Generation = YES;\n'
                '\t\t\t\tINFOPLIST_KEY_UISupportedInterfaceOrientations = UIInterfaceOrientationPortrait;\n'
                f'\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = {spec.get("ios","17.0")};\n'
                '\t\t\t\tLD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks";\n\t\t\t\tMARKETING_VERSION = ' + spec.get('version','0.1') + ';\n' + (f'\t\t\t\tDEVELOPMENT_TEAM = {spec["team"]};\n' if spec.get('team') else '') + ''
                f'{infoline}\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = {bundle};\n\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";\n\t\t\t\tSWIFT_VERSION = 5.0;\n\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";\n')
    o.append("/* Begin XCBuildConfiguration section */")
    o.append(f'\t\t{I("pd_dbg")} /* Debug */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{common}\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;\n\t\t\t\tENABLE_TESTABILITY = YES;\n\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;\n\t\t\t\tONLY_ACTIVE_ARCH = YES;\n\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;\n\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";\n\t\t\t}};\n\t\t\tname = Debug;\n\t\t}};')
    o.append(f'\t\t{I("pd_rel")} /* Release */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{common}\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";\n\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;\n\t\t\t\tVALIDATE_PRODUCT = YES;\n\t\t\t}};\n\t\t\tname = Release;\n\t\t}};')
    o.append(f'\t\t{I("td_dbg")} /* Debug */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{tgt()}\t\t\t}};\n\t\t\tname = Debug;\n\t\t}};')
    o.append(f'\t\t{I("td_rel")} /* Release */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{tgt()}\t\t\t}};\n\t\t\tname = Release;\n\t\t}};')
    o.append("/* End XCBuildConfiguration section */\n")
    o.append("/* Begin XCConfigurationList section */")
    for k, a, b in (("pcl", "pd_dbg", "pd_rel"), ("tcl", "td_dbg", "td_rel")):
        o.append(f'\t\t{I(k)} = {{\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t{I(a)} /* Debug */,\n\t\t\t\t{I(b)} /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};')
    o.append("/* End XCConfigurationList section */\n")
    o.append("/* Begin XCRemoteSwiftPackageReference section */")
    for p in pkgs:
        kind = p.get("kind", "upToNextMajorVersion")
        o.append(f'\t\t{I("pr"+p["url"])} = {{\n\t\t\tisa = XCRemoteSwiftPackageReference;\n\t\t\trepositoryURL = "{p["url"]}";\n\t\t\trequirement = {{\n\t\t\t\tkind = {kind};\n\t\t\t\tminimumVersion = {p["min"]};\n\t\t\t}};\n\t\t}};')
    o.append("/* End XCRemoteSwiftPackageReference section */\n")
    o.append("/* Begin XCSwiftPackageProductDependency section */")
    for url, pr in prods:
        o.append(f'\t\t{I("pd"+pr)} /* {pr} */ = {{\n\t\t\tisa = XCSwiftPackageProductDependency;\n\t\t\tpackage = {I("pr"+url)};\n\t\t\tproductName = {pr};\n\t\t}};')
    o.append("/* End XCSwiftPackageProductDependency section */")
    body = "\n".join(o)
    return f"// !$*UTF8*$!\n{{\n\tarchiveVersion = 1;\n\tclasses = {{\n\t}};\n\tobjectVersion = 56;\n\tobjects = {{\n\n{body}\n\t}};\n\trootObject = {I('proj')} /* Project object */;\n}}\n"

if __name__ == "__main__":
    spec_path = sys.argv[1]
    spec = json.load(open(spec_path))
    out = os.path.join(os.path.dirname(os.path.abspath(spec_path)), spec["name"] + ".xcodeproj")
    os.makedirs(out, exist_ok=True)
    open(os.path.join(out, "project.pbxproj"), "w").write(gen(spec))
    print("Zapisano", out)
