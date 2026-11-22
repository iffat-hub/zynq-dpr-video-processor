"""Create a standalone PYNQ-Z2 video platform/application using Vitis 2026.1."""
import json
import os
from pathlib import Path
import zipfile
import vitis
from diagnose_vitis import capture_server


def prepare_video(root, workspace, limit):
    binary=root/"build/bad_apple_video.bin"
    metadata=json.loads(binary.with_suffix(".bin.json").read_text())
    if (metadata["width"],metadata["height"],metadata["fps"])!=(640,480,10):
        raise ValueError("Hardware requires 640x480 at 10 fps")
    frames=min(limit,metadata["frames"]) if limit else metadata["frames"]
    offsets=metadata["frame_offsets_bytes"][:frames+1]
    if not frames or len(offsets)!=frames+1 or offsets[0]!=0 or any(b<=a or a%4 or b%4 for a,b in zip(offsets,offsets[1:])):
        raise ValueError("Invalid frame offsets")
    if any(b-a>0x7fffff for a,b in zip(offsets,offsets[1:])):
        raise ValueError("A frame exceeds the DMA transfer limit")
    stage=workspace/"generated"
    stage.mkdir()
    data=binary.read_bytes()[:offsets[-1]]
    if len(data)!=offsets[-1]: raise ValueError("Truncated video binary")
    (stage/"video.bin").write_bytes(data)
    (stage/"video_data.h").write_text(
        '#ifndef VIDEO_DATA_H\n#define VIDEO_DATA_H\n#include <stdint.h>\n'
        f'#define VIDEO_FRAME_COUNT {frames}U\n#define VIDEO_ENCODED_BYTES {len(data)}U\n'
        'extern const unsigned char video_data[];\n'
        f'static const uint32_t video_offsets[{frames+1}] = {{'+','.join(f'{n}U' for n in offsets)+'};\n#endif\n')
    # Binary inclusion avoids compiling a 100+ MB textual C initializer.
    path=str(workspace/"video_playback/src/video.bin").replace('\\','\\\\').replace('"','\\"')
    assembly=('.section .rodata.video_data,"a",%progbits\n.balign 64\n.global video_data\n'
              'video_data:\n.incbin "'+path+'"\n.size video_data, .-video_data\n.previous\n')
    (stage/"video_blob.c").write_text('__asm__('+json.dumps(assembly)+');\n')
    return stage,frames,len(data)


def prepare_partials(partials,workspace,stage):
    """Stage fx_*_partial.bin for PCAP: the Zynq devcfg DMA reads little-endian
    32-bit words from DDR, while write_bitstream -bin_file stores each
    configuration word big-endian, so swap the bytes of every word here."""
    names=[]; header=['#ifndef FX_DATA_H','#define FX_DATA_H']; assembly=''
    for effect in ('mono','invert'):
        raw=(partials/f'fx_{effect}_partial.bin').read_bytes()
        if len(raw)%4: raise ValueError(f'fx_{effect} partial is not word aligned')
        sync=raw.find(bytes.fromhex('aa995566'))
        if sync<0 or sync%4: raise ValueError(f'fx_{effect} partial has no aligned sync word')
        swapped=bytearray(raw); swapped[0::4],swapped[1::4],swapped[2::4],swapped[3::4]=raw[3::4],raw[2::4],raw[1::4],raw[0::4]
        name=f'fx_{effect}.bin'; (stage/name).write_bytes(swapped); names.append(name)
        header+=[f'#define FX_{effect.upper()}_BYTES {len(raw)}U',f'extern const unsigned char fx_{effect}_data[];']
        path=str(workspace/'video_playback/src'/name).replace('\\','\\\\').replace('"','\\"')
        assembly+=(f'.section .rodata.fx_{effect}_data,"a",%progbits\n.balign 64\n.global fx_{effect}_data\n'
                   f'fx_{effect}_data:\n.incbin "{path}"\n.size fx_{effect}_data, .-fx_{effect}_data\n.previous\n')
    (stage/'fx_data.h').write_text('\n'.join(header+['#endif',''])  )
    (stage/'fx_blob.c').write_text('__asm__('+json.dumps(assembly)+');\n')
    return names+['fx_data.h','fx_blob.c']


def prepare_launch(xsa,workspace):
    """Write a Vitis hardware launch config. Returns False for a pre-implementation
    XSA (no bitstream, e.g. the reconfigurable builds, programmed with xsdb)."""
    with zipfile.ZipFile(xsa) as archive:
        bits=[name for name in archive.namelist() if name.endswith('.bit')]
        if not bits: return False
        if len(bits)!=1: raise RuntimeError('Expected one bitstream in video XSA')
        ide=workspace/'video_playback/_ide'
        (ide/'bitstream').mkdir(parents=True,exist_ok=True)
        (ide/'psinit').mkdir(parents=True,exist_ok=True)
        bitname=Path(bits[0]).name
        (ide/'bitstream'/bitname).write_bytes(archive.read(bits[0]))
        (ide/'psinit/ps7_init.tcl').write_bytes(archive.read('ps7_init.tcl'))
    launch={
        'type':'tcf-debug','request':'launch','name':'video_playback_hw',
        'debugType':'baremetal-zynq',
        'attachToRunningTargetOptions':{'targetSetupMode':'standalone',
            'executeScript':True,'scriptPath':''},
        'autoAttachProcessChildren':False,
        'pathMap':[],
        'target':{'targetConnectionId':'Local','peersIniPath':'../../_ide/.peers.ini','context':'zynq'},
        'targetSetup':{
            'resetSystem':True,'programDevice':True,'partialBitstream':False,
            'skipRevisionCheck':False,'device':{'plDevice':'Auto Detect','psDevice':'Auto Detect'},
            'resetAPU':False,
            'bitstreamFile':'${workspaceFolder}/video_playback/_ide/bitstream/'+bitname,
            'zynqInitialization':{'isFsbl':False,
                'usingFSBL':{'initWithFSBL':False,
                    'fsblFile':'${workspaceFolder}/video_platform/export/video_platform/sw/boot/fsbl.elf',
                    'fsblExitSymbol':'FsblHandoffJtagExit'},
                'usingPs7Init':{'runPs7Init':True,'runPs7PostInit':True,
                    'ps7InitTclFile':'${workspaceFolder}/video_playback/_ide/psinit/ps7_init.tcl'}},
            'downloadElf':[{'core':'ps7_cortexa9_0','resetProcessor':True,
                'elfFile':'${workspaceFolder}/video_playback/build/video_playback.elf',
                'stopAtEntry':False,'isSelfRelocatingApp':False,'relativeAddress':''}],
            'crossTriggerBreakpoints':{'isSelected':False,'breakpoints':[]}},
        'internalConsoleOptions':'openOnSessionStart',
    }
    (ide/'launch.json').write_text(json.dumps({'version':'0.2.0','configurations':[launch]},indent=2)+'\n')
    return True


def main():
    root=Path(os.environ["VIDEO_ROOT"]).resolve()
    workspace=Path(os.environ["VIDEO_WORKSPACE"]).resolve()
    limit=int(os.environ.get("VIDEO_FRAME_LIMIT","100"))
    xsa=Path(os.environ.get("VIDEO_XSA",str(root/"build/pynq_video/video_playback.xsa"))).resolve()
    for name in ("video_platform","video_playback","generated"):
        if (workspace/name).exists(): raise RuntimeError(f"Existing component: {workspace/name}; choose a fresh workspace")
    stage,frames,size=prepare_video(root,workspace,limit)
    firmware=Path(os.environ.get("VIDEO_FIRMWARE_DIR",str(root/"firmware/video"))).resolve()
    extra=[]
    if os.environ.get("VIDEO_PARTIALS"):
        extra=prepare_partials(Path(os.environ["VIDEO_PARTIALS"]).resolve(),workspace,stage)
    client=vitis.create_client()
    thread=capture_server(client,workspace/"server.log")
    try:
        client.update_workspace(path=str(workspace))
        platform=client.create_platform_component(
            name="video_platform",hw_design=str(xsa),
            os="standalone",cpu="ps7_cortexa9_0",domain_name="standalone_ps7_cortexa9_0",compiler="gcc")
        if platform.build()!=0: raise RuntimeError("Video platform build failed")
        xpfms=list((workspace/"video_platform/export").rglob("*.xpfm"))
        if len(xpfms)!=1: raise RuntimeError("Missing exported video platform")
        app=client.create_app_component(name="video_playback",platform=str(xpfms[0]),
            domain="standalone_ps7_cortexa9_0",template="empty_application")
        template=Path(os.environ["XILINX_VITIS"])/"data/embeddedsw/lib/sw_apps/hello_world/src"
        app.import_files(from_loc=str(template),files=["platform.c","platform.h"],dest_dir_in_cmp="src")
        app.import_files(from_loc=str(firmware),files=["main.c"],dest_dir_in_cmp="src")
        app.import_files(from_loc=str(stage),files=["video.bin","video_blob.c","video_data.h"]+extra,dest_dir_in_cmp="src")
        if app.build()!=0: raise RuntimeError("Video application build failed")
        elfs=list((workspace/"video_playback/build").rglob("video_playback.elf"))
        if len(elfs)!=1: raise RuntimeError("Missing video ELF")
        launch=prepare_launch(xsa,workspace)
        manifest={"workspace":str(workspace),"platform":str(xpfms[0]),"elf":str(elfs[0]),
                  "xsa":str(xsa),"frames":frames,
                  "duration_seconds":frames/10,"encoded_bytes":size,
                  "launch":"video_playback_hw" if launch else None}
        (workspace/"video_build.json").write_text(json.dumps(manifest,indent=2)+'\n')
        print(json.dumps(manifest,indent=2),flush=True)
    finally:
        vitis.dispose(); thread.join(timeout=5)
        print(f"Backend log: {workspace/'server.log'}",flush=True)


if __name__=="__main__": main()
