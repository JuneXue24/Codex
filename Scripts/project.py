"""Regenerate the Xcode project using only Python's standard library."""
from pathlib import Path
import hashlib
import json
import os
from xml.etree import ElementTree as ET

root = Path(__file__).resolve().parent.parent
project = root / "IdeaBox.xcodeproj"
project.mkdir(exist_ok=True)
objects = {}
def uid(name):
    return hashlib.sha256(name.encode()).hexdigest()[:24].upper()
def add(key, cls, **fields):
    objects[uid(key)] = {"isa": cls, **fields}
    return uid(key)
def serialize(v, depth=0):
    if isinstance(v, dict):
        return "{\n" + "".join("\t"*(depth+1) + json.dumps(str(k),ensure_ascii=False) + " = " + serialize(val,depth+1) + ";\n" for k,val in v.items()) + "\t"*depth + "}"
    if isinstance(v, list):
        return "(" + ", ".join(serialize(x,depth+1) for x in v) + ")"
    return json.dumps(str(v),ensure_ascii=False)
source_refs, source_builds = [], []
file_types = {".swift":"sourcecode.swift", ".h":"sourcecode.c.h",".c":"sourcecode.c.c"}
for p in sorted((root/"Sources").iterdir()):
    if p.suffix not in file_types: continue
    ref=add("ref-"+p.name,"PBXFileReference",lastKnownFileType=file_types[p.suffix],path=p.name,sourceTree="<group>")
    source_refs.append(ref)
    if p.suffix != ".h": source_builds.append(add("build-"+p.name,"PBXBuildFile",fileRef=ref))
src=add("sources","PBXGroup",children=source_refs,path="Sources",sourceTree="<group>")
icon=add("icon","PBXFileReference",lastKnownFileType="image.icns",path="IdeaBox.icns",sourceTree="<group>")
info=add("info","PBXFileReference",lastKnownFileType="text.plist.xml",path="Info.plist",sourceTree="<group>")
resources=add("resources","PBXGroup",children=[icon,info],path="Resources",sourceTree="<group>")
prod=add("app","PBXFileReference",explicitFileType="wrapper.application",includeInIndex=0,path="IdeaBox.app",sourceTree="BUILT_PRODUCTS_DIR")
products=add("products","PBXGroup",children=[prod],name="Products",sourceTree="<group>")
main=add("group","PBXGroup",children=[src,resources,products],sourceTree="<group>")
source_phase=add("sources-phase","PBXSourcesBuildPhase",buildActionMask=2147483647,files=source_builds,runOnlyForDeploymentPostprocessing=0)
res_phase=add("resources-phase","PBXResourcesBuildPhase",buildActionMask=2147483647,files=[add("icon-build","PBXBuildFile",fileRef=icon)],runOnlyForDeploymentPostprocessing=0)
frameworks=add("link","PBXFrameworksBuildPhase",buildActionMask=2147483647,files=[],runOnlyForDeploymentPostprocessing=0)
def configs(name, settings):
    configs=[]
    for mode in ["Debug","Release"]:
        opts=settings.copy()
        if name=="target":
            opts["SWIFT_OPTIMIZATION_LEVEL"]="-Onone" if mode=="Debug" else "-O"
            opts["ONLY_ACTIVE_ARCH"]="YES" if mode=="Debug" else "NO"
        configs.append(add(name+mode,"XCBuildConfiguration",name=mode,buildSettings=opts))
    return add(name+"-configs","XCConfigurationList",buildConfigurations=configs,defaultConfigurationIsVisible=0,defaultConfigurationName="Release")
target_config=configs("target",{"PRODUCT_NAME":"IdeaBox","PRODUCT_BUNDLE_IDENTIFIER":"studio.shinian.IdeaBox","INFOPLIST_FILE":"Resources/Info.plist","GENERATE_INFOPLIST_FILE":"NO","SWIFT_OBJC_BRIDGING_HEADER":"Sources/Bridge.h","OTHER_LDFLAGS":["$(inherited)","-lcmark-gfm","-larchive"],"SWIFT_VERSION":"5.0","CODE_SIGN_IDENTITY":"-","CODE_SIGN_STYLE":"Manual","ENABLE_APP_SANDBOX":"NO","ENABLE_HARDENED_RUNTIME":"NO","LD_RUNPATH_SEARCH_PATHS":["$(inherited)","@executable_path/../Frameworks"]})
project_config=configs("project",{"MACOSX_DEPLOYMENT_TARGET":"14.0","SDKROOT":"macosx","CLANG_ENABLE_MODULES":"YES","SUPPORTED_PLATFORMS":"macosx","SWIFT_STRICT_CONCURRENCY":"minimal"})
target=add("target","PBXNativeTarget",name="IdeaBox",productName="IdeaBox",productReference=prod,productType="com.apple.product-type.application",buildConfigurationList=target_config,buildPhases=[source_phase,frameworks,res_phase],buildRules=[],dependencies=[])
shareSource=add("share-source","PBXFileReference",lastKnownFileType="sourcecode.swift",path="Controller.swift",sourceTree="<group>")
shareInfo=add("share-info","PBXFileReference",lastKnownFileType="text.plist.xml",path="Info.plist",sourceTree="<group>")
shareEnt=add("share-ent","PBXFileReference",lastKnownFileType="text.plist.entitlements",path="Share.entitlements",sourceTree="<group>")
shareGroup=add("share-group","PBXGroup",children=[shareSource,shareInfo,shareEnt],path="Share",sourceTree="<group>")
objects[main]["children"].insert(2,shareGroup)
shareProduct=add("share-product","PBXFileReference",explicitFileType="wrapper.app-extension",includeInIndex=0,path="IdeaBoxShare.appex",sourceTree="BUILT_PRODUCTS_DIR")
objects[products]["children"].append(shareProduct)
sharePhase=add("share-src-phase","PBXSourcesBuildPhase",buildActionMask=2147483647,files=[add("share-build","PBXBuildFile",fileRef=shareSource)],runOnlyForDeploymentPostprocessing=0)
shareCfg=configs("share",{"PRODUCT_NAME":"IdeaBoxShare","PRODUCT_BUNDLE_IDENTIFIER":"studio.shinian.IdeaBox.Share","INFOPLIST_FILE":"Share/Info.plist","CODE_SIGN_ENTITLEMENTS":"Share/Share.entitlements","CODE_SIGN_IDENTITY":"-","CODE_SIGN_STYLE":"Manual","SWIFT_VERSION":"5.0","SKIP_INSTALL":"YES","APPLICATION_EXTENSION_API_ONLY":"YES","ENABLE_APP_SANDBOX":"YES"})
shareTarget=add("share-target","PBXNativeTarget",name="IdeaBoxShare",productName="IdeaBoxShare",productReference=shareProduct,productType="com.apple.product-type.app-extension",buildConfigurationList=shareCfg,buildPhases=[sharePhase],buildRules=[],dependencies=[])
proxy=add("share-proxy","PBXContainerItemProxy",containerPortal=uid("project"),proxyType=1,remoteGlobalIDString=shareTarget,remoteInfo="IdeaBoxShare")
objects[target]["dependencies"].append(add("share-dependency","PBXTargetDependency",target=shareTarget,targetProxy=proxy))
embedFile=add("embed-build","PBXBuildFile",fileRef=shareProduct,settings={"ATTRIBUTES":["RemoveHeadersOnCopy","CodeSignOnCopy"]})
objects[target]["buildPhases"].append(add("embed-extensions","PBXCopyFilesBuildPhase",name="Embed App Extensions",dstPath="",dstSubfolderSpec=13,buildActionMask=2147483647,files=[embedFile],runOnlyForDeploymentPostprocessing=0))
pid=add("project","PBXProject",attributes={"LastSwiftUpdateCheck":"1600","LastUpgradeCheck":"1600"},buildConfigurationList=project_config,compatibilityVersion="Xcode 14.0",developmentRegion="zh_CN",hasScannedForEncodings=0,knownRegions=["zh_CN","en","Base"],mainGroup=main,productRefGroup=products,projectDirPath="",projectRoot="",targets=[target,shareTarget])
(project/"project.pbxproj").write_text("// !$*UTF8*$!\n"+serialize({"archiveVersion":1,"classes":{},"objectVersion":56,"objects":objects,"rootObject":pid})+"\n")
scheme=ET.Element("Scheme",LastUpgradeVersion="1600",version="1.7")
build=ET.SubElement(scheme,"BuildAction",parallelizeBuildables="YES",buildImplicitDependencies="YES")
entry=ET.SubElement(ET.SubElement(build,"BuildActionEntries"),"BuildActionEntry",**{"buildFor"+t:"YES" for t in ["Testing","Running","Profiling","Archiving","Analyzing"]})
def reference(node):
    return ET.SubElement(node,"BuildableReference",BuildableIdentifier="primary",BlueprintIdentifier=target,BuildableName="IdeaBox.app",BlueprintName="IdeaBox",ReferencedContainer="container:IdeaBox.xcodeproj")
reference(entry)
ET.SubElement(scheme,"TestAction",buildConfiguration="Debug",selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB",selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB",shouldUseLaunchSchemeArgsEnv="YES")
launch=ET.SubElement(scheme,"LaunchAction",buildConfiguration="Debug",selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB",selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB",launchStyle="0",useCustomWorkingDirectory="NO",ignoresPersistentStateOnLaunch="NO",debugDocumentVersioning="YES",allowLocationSimulation="YES")
reference(ET.SubElement(launch,"BuildableProductRunnable",runnableDebuggingMode="0"))
profile=ET.SubElement(scheme,"ProfileAction",buildConfiguration="Release",shouldUseLaunchSchemeArgsEnv="YES",savedToolIdentifier="",useCustomWorkingDirectory="NO",debugDocumentVersioning="YES")
reference(ET.SubElement(profile,"BuildableProductRunnable",runnableDebuggingMode="0"))
ET.SubElement(scheme,"AnalyzeAction",buildConfiguration="Debug")
ET.SubElement(scheme,"ArchiveAction",buildConfiguration="Release",revealArchiveInOrganizer="YES")
folder=project/"xcshareddata"/"xcschemes";folder.mkdir(parents=True,exist_ok=True)
ET.indent(scheme)
ET.ElementTree(scheme).write(folder/"IdeaBox.xcscheme",encoding="utf-8",xml_declaration=True)

