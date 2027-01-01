from pathlib import Path

base = Path("iOS/BeautyRepo.xcodeproj")


def ref(i):
    return "AE" + f"{i:022X}"


def group(ids):
    return "(" + "".join(ref(i) + ", " for i in ids) + ")"


t = []


def obj(n, kind, fields):
    t.append(
        f"\t\t{ref(n)} = {{\n\t\t\tisa = {kind};\n"
        + "".join(f"\t\t\t{k} = {v};\n" for k, v in fields.items())
        + "\t\t};"
    )


src = sorted(p.name for p in Path("iOS/BeautyRepo").glob("*.swift"))
resources = {
    "Assets.xcassets": "folder.assetcatalog",
    "PrivacyInfo.xcprivacy": "text.xml",
}
for ext, kind in [("webp", "image.webp"), ("json", "text.json")]:
    for p in sorted(Path("iOS/BeautyRepo").glob("*." + ext)):
        resources[p.name] = kind
names = {
    **{s: "sourcecode.swift" for s in src},
    **resources,
    "Info.plist": "text.plist.xml",
}
for i, (name, kind) in enumerate(names.items()):
    obj(
        100 + i,
        "PBXFileReference",
        dict(lastKnownFileType=kind, path=name, sourceTree='"<group>"'),
    )
    if name != "Info.plist":
        obj(200 + i, "PBXBuildFile", dict(fileRef=ref(100 + i)))
obj(
    1,
    "PBXProject",
    dict(
        attributes="{ BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 2600; LastUpgradeCheck = 2600; TargetAttributes = { "
        + ref(6)
        + " = { CreatedOnToolsVersion = 26.0; ProvisioningStyle = Automatic; }; }; }",
        buildConfigurationList=ref(8),
        compatibilityVersion='"Xcode 14.0"',
        developmentRegion="ja",
        hasScannedForEncodings=0,
        knownRegions="(ja, en, Base,)",
        mainGroup=ref(2),
        productRefGroup=ref(4),
        projectDirPath='""',
        projectRoot='""',
        targets=group([6]),
    ),
)
obj(2, "PBXGroup", dict(children=group([3, 4]), sourceTree='"<group>"'))
obj(
    3,
    "PBXGroup",
    dict(
        children=group(range(100, 100 + len(names))),
        path="BeautyRepo",
        sourceTree='"<group>"',
    ),
)
obj(4, "PBXGroup", dict(children=group([5]), name="Products", sourceTree='"<group>"'))
obj(
    5,
    "PBXFileReference",
    dict(
        explicitFileType="wrapper.application",
        includeInIndex=0,
        path="BeautyRepo.app",
        sourceTree="BUILT_PRODUCTS_DIR",
    ),
)
obj(
    6,
    "PBXNativeTarget",
    dict(
        buildConfigurationList=ref(9),
        buildPhases=group([7, 14, 15]),
        buildRules="()",
        dependencies="()",
        name="BeautyRepo",
        productName="BeautyRepo",
        productReference=ref(5),
        productType='"com.apple.product-type.application"',
    ),
)
for i, kind, ids in [
    (7, "Sources", range(200, 200 + len(src))),
    (14, "Frameworks", []),
    (15, "Resources", range(200 + len(src), 200 + len(src) + len(resources))),
]:
    obj(
        i,
        "PBX" + kind + "BuildPhase",
        dict(
            buildActionMask=2147483647,
            files=group(ids),
            runOnlyForDeploymentPostprocessing=0,
        ),
    )
for i, ids in [(8, [16, 17]), (9, [18, 19])]:
    obj(
        i,
        "XCConfigurationList",
        dict(
            buildConfigurations=group(ids),
            defaultConfigurationIsVisible=0,
            defaultConfigurationName="Release",
        ),
    )
project = dict(
    ALWAYS_SEARCH_USER_PATHS="NO",
    CLANG_ENABLE_MODULES="YES",
    CLANG_ENABLE_OBJC_ARC="YES",
    ENABLE_USER_SCRIPT_SANDBOXING="YES",
    IPHONEOS_DEPLOYMENT_TARGET="17.0",
    SDKROOT="iphoneos",
    SWIFT_VERSION="5.0",
    SWIFT_STRICT_CONCURRENCY="targeted",
    GCC_C_LANGUAGE_STANDARD="gnu17",
)
target = dict(
    ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon",
    ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS="NO",
    CODE_SIGN_STYLE="Automatic",
    CURRENT_PROJECT_VERSION=3,
    GENERATE_INFOPLIST_FILE="NO",
    INFOPLIST_FILE="BeautyRepo/Info.plist",
    LD_RUNPATH_SEARCH_PATHS='"$(inherited) @executable_path/Frameworks"',
    MARKETING_VERSION="1.0.1",
    PRODUCT_BUNDLE_IDENTIFIER="com.seventhwell.BeautyRepo",
    PRODUCT_NAME="BeautyRepo",
    SUPPORTED_PLATFORMS='"iphoneos iphonesimulator"',
    SUPPORTS_MACCATALYST="NO",
    SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD="NO",
    TARGETED_DEVICE_FAMILY='"1"',
    SWIFT_EMIT_LOC_STRINGS="YES",
)
for i, variant, values in [
    (
        16,
        "Debug",
        dict(
            project,
            DEBUG_INFORMATION_FORMAT="dwarf",
            ENABLE_TESTABILITY="YES",
            SWIFT_ACTIVE_COMPILATION_CONDITIONS='"DEBUG $(inherited)"',
            SWIFT_OPTIMIZATION_LEVEL='"-Onone"',
        ),
    ),
    (
        17,
        "Release",
        dict(
            project,
            DEBUG_INFORMATION_FORMAT='"dwarf-with-dsym"',
            SWIFT_COMPILATION_MODE="wholemodule",
            SWIFT_OPTIMIZATION_LEVEL='"-O"',
            VALIDATE_PRODUCT="YES",
            ENABLE_NS_ASSERTIONS="NO",
        ),
    ),
    (18, "Debug", target),
    (19, "Release", target),
]:
    obj(
        i,
        "XCBuildConfiguration",
        dict(
            buildSettings="{\n"
            + "".join(f"\t\t\t\t{k} = {v};\n" for k, v in values.items())
            + "\t\t\t}",
            name=variant,
        ),
    )
(base / "project.pbxproj").write_text(
    "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 56;\n\tobjects = {\n"
    + "\n".join(t)
    + "\n\t};\n\trootObject = "
    + ref(1)
    + ";\n}\n"
)
r = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ref(6)}" BuildableName="BeautyRepo.app" BlueprintName="BeautyRepo" ReferencedContainer="container:BeautyRepo.xcodeproj"/>'
(
    base / "xcshareddata/xcschemes/BeautyRepo.xcscheme"
).write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries>
      <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
        {r}
      </BuildActionEntry>
    </BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
    <Testables/>
  </TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">
      {r}
    </BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">
      {r}
    </BuildableProductRunnable>
  </ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
""")
