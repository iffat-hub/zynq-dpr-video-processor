/* Standalone video with processor-driven partial reconfiguration (DFX).
 * Program the matching full bitstream (full_fx_mono.bit) before running.
 * RLE packets are read by MM2S DMA from an embedded read-only array in DDR.
 * The hardware publishes completed frames at VBLANK and repeats them six times.
 *
 * The board slide switch (status bit 3) selects the pixel effect: low = fx_mono
 * (original colours), high = fx_invert. When it changes, this program decouples
 * the effect partition, writes the matching partial bitstream through the
 * devcfg PCAP, and re-couples it. DMA, decoder, frame store and video timing
 * are static logic and keep running; playback is not restarted.
 */
#include "platform.h"
#include "xparameters.h"
#include "xaxidma.h"
#include "xil_io.h"
#include "xil_cache.h"
#include "xil_printf.h"
#include "xstatus.h"
#include "sleep.h"
#include "xdevcfg.h"
#include "video_data.h"
#include "fx_data.h"

#define VIDEO_DMA_BASE 0x40400000U
#define VIDEO_STATUS_BASE 0x41200000U
#define VIDEO_DECOUPLE (VIDEO_STATUS_BASE + 8U) /* AXI GPIO channel 2 data */
#define STATUS_DECOUPLED 0x4U
#define STATUS_SWITCH 0x8U
#define DEVCFG_BASE 0xF8007000U
#define FX_DEBOUNCE_POLLS 20U /* polls are about 1 ms apart */
static XAxiDma dma;
static XDcfg devcfg;
static u32 fx_loaded;   /* 0 = fx_mono, 1 = fx_invert */
static u32 fx_stable;
static int fx_disabled;
static void fx_poll(void);

static u32 presented(void) { return Xil_In32(VIDEO_STATUS_BASE) >> 8; }
static int wait_presented(u32 minimum)
{
    u32 n;
    for (n=0;n<2000U;n++) {
        if (presented()>=minimum) return XST_SUCCESS;
        fx_poll();
        usleep(1000);
    }
    xil_printf("Display timeout: need frame %u, status=0x%x\r\n",
               minimum,Xil_In32(VIDEO_STATUS_BASE));
    return XST_FAILURE;
}

static int wait_decoupled(u32 want)
{
    u32 n;
    for (n=0;n<200U;n++) {
        if (((Xil_In32(VIDEO_STATUS_BASE)&STATUS_DECOUPLED)!=0U)==(want!=0U)) return XST_SUCCESS;
        usleep(1000);
    }
    return XST_FAILURE;
}

/* The partial .bin is stored byte-swapped by the build so that each 32-bit
 * word read from DDR is a configuration word (sync word 0xAA995566). */
static int fx_image_valid(const unsigned char *data,u32 bytes)
{
    u32 n;
    if (bytes<64U || (bytes&3U) || ((UINTPTR)data&63U)) return 0;
    for (n=0;n+4U<=bytes && n<512U;n+=4U)
        if (Xil_In32((UINTPTR)(data+n))==0xAA995566U) return 1;
    return 0;
}

static int pcap_write(const unsigned char *data,u32 bytes)
{
    u32 status, n;
    XDcfg_IntrClear(&devcfg,XDCFG_IXR_PCFG_DONE_MASK|XDCFG_IXR_D_P_DONE_MASK|
                    XDCFG_IXR_DMA_DONE_MASK|XDCFG_IXR_ERROR_FLAGS_MASK);
    if (XDcfg_Transfer(&devcfg,(u8 *)data,bytes/4U,(u8 *)XDCFG_DMA_INVALID_ADDRESS,0,
                       XDCFG_NON_SECURE_PCAP_WRITE)!=XST_SUCCESS) return XST_FAILURE;
    for (n=0;;n++) {
        status=XDcfg_IntrGetStatus(&devcfg);
        if (status&XDCFG_IXR_ERROR_FLAGS_MASK) {
            xil_printf("PCAP error, interrupt status 0x%x\r\n",status);
            return XST_FAILURE;
        }
        if (status&XDCFG_IXR_DMA_DONE_MASK) break;
        if (n>=2000U) { xil_printf("PCAP DMA timeout, status 0x%x\r\n",status); return XST_FAILURE; }
        usleep(1000);
    }
    for (n=0;n<200U;n++) {
        if (XDcfg_IntrGetStatus(&devcfg)&XDCFG_IXR_D_P_DONE_MASK) return XST_SUCCESS;
        usleep(1000);
    }
    xil_printf("PCAP: data sent, D_P_DONE not reported (status 0x%x)\r\n",XDcfg_IntrGetStatus(&devcfg));
    return XST_SUCCESS;
}

static void fx_swap(u32 want)
{
    const unsigned char *data=want?fx_invert_data:fx_mono_data;
    u32 bytes=want?FX_INVERT_BYTES:FX_MONO_BYTES;
    u32 before=Xil_In32(VIDEO_STATUS_BASE)>>8;
    Xil_Out32(VIDEO_DECOUPLE,1U);
    if (wait_decoupled(1U)!=XST_SUCCESS) {
        xil_printf("Effect did not decouple; swap skipped\r\n");
        Xil_Out32(VIDEO_DECOUPLE,0U);
        fx_disabled=1;
        return;
    }
    if (pcap_write(data,bytes)!=XST_SUCCESS) {
        /* Stay decoupled: the static mux keeps showing plain pixels. */
        xil_printf("Partial reconfiguration FAILED; effect left decoupled\r\n");
        fx_disabled=1;
        return;
    }
    fx_loaded=want;
    Xil_Out32(VIDEO_DECOUPLE,0U);
    if (wait_decoupled(0U)!=XST_SUCCESS) xil_printf("Effect did not re-couple\r\n");
    xil_printf("Swapped to %s (%u bytes); %u frames presented during the swap\r\n",
               want?"fx_invert":"fx_mono",bytes,(Xil_In32(VIDEO_STATUS_BASE)>>8)-before);
}

/* Call about once per millisecond. Swaps when the switch has held a new value. */
static void fx_poll(void)
{
    u32 want=(Xil_In32(VIDEO_STATUS_BASE)&STATUS_SWITCH)?1U:0U;
    if (fx_disabled || want==fx_loaded) { fx_stable=0; return; }
    if (++fx_stable<FX_DEBOUNCE_POLLS) return;
    fx_stable=0;
    fx_swap(want);
}

static int fx_init(void)
{
    XDcfg_Config *config;
#ifdef SDT
    config=XDcfg_LookupConfig(DEVCFG_BASE);
#else
    config=XDcfg_LookupConfig(XPAR_XDCFG_0_DEVICE_ID);
#endif
    if (!config || XDcfg_CfgInitialize(&devcfg,config,config->BaseAddr)!=XST_SUCCESS) return XST_FAILURE;
    if (!fx_image_valid(fx_mono_data,FX_MONO_BYTES) || !fx_image_valid(fx_invert_data,FX_INVERT_BYTES)) {
        xil_printf("Embedded partial bitstreams are missing the sync word\r\n");
        return XST_FAILURE;
    }
    Xil_DCacheFlushRange((UINTPTR)fx_mono_data,FX_MONO_BYTES);
    Xil_DCacheFlushRange((UINTPTR)fx_invert_data,FX_INVERT_BYTES);
    XDcfg_EnablePCAP(&devcfg);
    XDcfg_SetControlRegister(&devcfg,XDCFG_CTRL_PCAP_PR_MASK);
    Xil_Out32(VIDEO_DECOUPLE,0U);
    fx_loaded=0; /* full_fx_mono.bit was just programmed */
    return XST_SUCCESS;
}

int main(void)
{
    XAxiDma_Config *config;
    u32 frame, length, elapsed, status;
    int result=XST_FAILURE;
    init_platform();
    xil_printf("\r\nRLE video with partial reconfiguration: switch low = original, high = inverted\r\n");
#ifdef SDT
    config=XAxiDma_LookupConfig(VIDEO_DMA_BASE);
#else
    config=XAxiDma_LookupConfig(XPAR_AXIDMA_0_DEVICE_ID);
#endif
    if (!config || XAxiDma_CfgInitialize(&dma,config)!=XST_SUCCESS || XAxiDma_HasSg(&dma)) goto done;
    XAxiDma_IntrDisable(&dma,XAXIDMA_IRQ_ALL_MASK,XAXIDMA_DMA_TO_DEVICE);
    if (video_offsets[0]!=0 || video_offsets[VIDEO_FRAME_COUNT]!=VIDEO_ENCODED_BYTES ||
        ((UINTPTR)video_data & 63U)) goto done;
    if (fx_init()!=XST_SUCCESS) { xil_printf("PCAP/effect setup failed\r\n"); goto done; }
    if (presented()!=0) {
        xil_printf("Reprogram FPGA before restarting from frame zero\r\n");
        goto done;
    }
    xil_printf("Embedded video in DDR at 0x%x: %u frames, %u bytes\r\n",
               (u32)(UINTPTR)video_data,VIDEO_FRAME_COUNT,VIDEO_ENCODED_BYTES);
    Xil_DCacheFlushRange((UINTPTR)video_data,VIDEO_ENCODED_BYTES);
    for (frame=0;frame<VIDEO_FRAME_COUNT;frame++) {
        /* Bound prefetch to two frames. This makes transfer/display timeouts
         * independent of the compression ratio, including all-black frames. */
        if (frame>1U && wait_presented(frame-1U)!=XST_SUCCESS) goto done;
        if (video_offsets[frame+1]<=video_offsets[frame]) goto done;
        length=video_offsets[frame+1]-video_offsets[frame];
        if ((length&3U) || length>0x7FFFFFU) goto done;
        if (XAxiDma_SimpleTransfer(&dma,(UINTPTR)(video_data+video_offsets[frame]),
                                   length,XAXIDMA_DMA_TO_DEVICE)!=XST_SUCCESS) goto done;
        elapsed=0;
        while (XAxiDma_Busy(&dma,XAXIDMA_DMA_TO_DEVICE)) {
            status=XAxiDma_ReadReg(dma.RegBase,XAXIDMA_TX_OFFSET+XAXIDMA_SR_OFFSET);
            if ((status&XAXIDMA_ERR_ALL_MASK) || elapsed>=2000U) {
                xil_printf("DMA error/timeout at frame %u: 0x%x\r\n",frame,status);
                goto done;
            }
            fx_poll();
            usleep(1000); elapsed++;
        }
        status=XAxiDma_ReadReg(dma.RegBase,XAXIDMA_TX_OFFSET+XAXIDMA_SR_OFFSET);
        if (status&XAXIDMA_ERR_ALL_MASK) goto done;
        if ((frame%30U)==0U || frame+1U==VIDEO_FRAME_COUNT)
            xil_printf("DMA submitted %u/%u frames; display presented %u\r\n",frame+1U,VIDEO_FRAME_COUNT,presented());
    }
    if (wait_presented(VIDEO_FRAME_COUNT)!=XST_SUCCESS) goto done;
    result=XST_SUCCESS;
done:
    xil_printf("Video %s; presented=%u\r\n",result==XST_SUCCESS?"complete (last frame held)":"FAILED",presented());
    if (result==XST_SUCCESS) {
        xil_printf("The switch still swaps the effect on the held frame.\r\n");
        for (;;) { fx_poll(); usleep(1000); }
    }
    cleanup_platform();
    return 1;
}
