/*****************************************************************************\
|                      Hazard3-Doom ULX5M-GS wrapper                         |
|                     SPDX-License-Identifier: Apache-2.0                     |
\*****************************************************************************/

`default_nettype none
module fpga_ulx5m_gs (
    input  wire        clk25,
    input  wire        btn0_n,
    output wire [7:0]  led_n,

    output wire        uart_tx,
    input  wire        uart_rx,

    output wire        sd_clk,
    output wire        sd_mosi,
    input  wire        sd_miso,
    output wire        sd_csn,

    output wire [12:0] sdram_a,
    output wire [1:0]  sdram_ba,
    inout  wire [15:0] sdram_d,
    output wire [1:0]  sdram_dqm,
    output wire        sdram_clk,
    output wire        sdram_cke,
    output wire        sdram_csn,
    output wire        sdram_rasn,
    output wire        sdram_casn,
    output wire        sdram_wen
);

/*
 * The Makefile defaults to 16 MHz. Explicit 25 MHz seed sweeps remain
 * available. The ULX5M build scripts can select 12, 16 or 20 MHz for hardware
 * bring-up; those clocks are generated from the board's 25 MHz oscillator by a
 * GateMate CC_PLL and then placed on the global clock network with CC_BUFG.
 */
wire clk_sys;
wire clock_ready;
wire config_rst_n;
wire rst_n_sys;

`ifdef ULX5M_SYS_CLK_12P5M
localparam integer SOC_CLK_HZ = 12500000;
`elsif ULX5M_SYS_CLK_12M
localparam integer SOC_CLK_HZ = 12000000;
`define ULX5M_USE_PLL
`define ULX5M_PLL_OUT_CLK 12.0
`elsif ULX5M_SYS_CLK_16M
localparam integer SOC_CLK_HZ = 16000000;
`define ULX5M_USE_PLL
`define ULX5M_PLL_OUT_CLK 16.0
`elsif ULX5M_SYS_CLK_20M
localparam integer SOC_CLK_HZ = 20000000;
`define ULX5M_USE_PLL
`define ULX5M_PLL_OUT_CLK 20.0
`else
localparam integer SOC_CLK_HZ = 25000000;
`endif

`ifdef ULX5M_USE_PLL
wire pll_clk;
wire pll_locked;

`ifdef ULX5M_SYS_CLK_16M
// 25 MHz reference, SPEED mode, internal feedback, 1920 MHz DCO.
// K=5, N1=12, N2=16, M1=2, M2=15, PDIV1=2.
// Output = 25 * 12 * 16 / (5 * 2 * 2 * 15) = 16 MHz.
// Configuration fields follow nextpnr ff473630 pack_clocking.cc.
CC_PLL_ADV #(
    .PLL_CFG_A (96'h01CB01106400140F08103082),
    .PLL_CFG_B (96'h01CB01106400140F08103082)
) system_pll_u (
    .USR_SEL_A_B         (1'b0),
`else
CC_PLL #(
    .REF_CLK    (25.0),
    .OUT_CLK    (`ULX5M_PLL_OUT_CLK),
    .LOW_JITTER (1),
    .LOCK_REQ   (1)
) system_pll_u (
`endif
    .CLK_REF             (clk25),
    .USR_CLK_REF         (1'b0),
    .CLK_FEEDBACK        (1'b0),
    .USR_LOCKED_STDY_RST (1'b0),
    .USR_PLL_LOCKED_STDY (),
    .USR_PLL_LOCKED      (pll_locked),
    .CLK0                (pll_clk),
    .CLK90               (),
    .CLK180              (),
    .CLK270              (),
    .CLK_REF_OUT         ()
);

CC_BUFG system_clock_buf_u (
    .I (pll_clk),
    .O (clk_sys)
);

assign clock_ready = pll_locked;
`elsif ULX5M_SYS_CLK_12P5M
// Configuration-initialized divide-by-two; no PLL or lock dependency.
reg divided_clk = 1'b0;
always @(posedge clk25) divided_clk <= ~divided_clk;
CC_BUFG system_clock_buf_u (.I(divided_clk), .O(clk_sys));
assign clock_ready = 1'b1;
`else
assign clk_sys = clk25;
assign clock_ready = 1'b1;
`endif

CC_USR_RSTN config_reset_u (
    .USR_RSTN (config_rst_n)
);

reset_sync reset_sync_u (
    .clk       (clk_sys),
    .rst_n_in  (config_rst_n & btn0_n & clock_ready),
    .rst_n_out (rst_n_sys)
);

`ifdef ULX5M_USE_PLL
`undef ULX5M_USE_PLL
`undef ULX5M_PLL_OUT_CLK
`endif

/* ULX5M LEDs are active-low. */
wire [7:0] gpio_out;
// Diagnostic LEDs override GPIO only when explicitly enabled.
wire diagnostic_cpu_rst_n;

/*
 * Native SDR SDRAM runtime IDs are shared with ULX3S because this target uses
 * the same Hazard3 ahb_sdram + ulx3s_sdram_controller implementation.
 */
localparam [31:0] FPGA_BUILD_ID           = 32'h554c354d; // ASCII "UL5M"
localparam [31:0] MEMORY_CORE_BUILD_ID    = 32'h53445235; // ASCII "SDR5"
localparam [31:0] MEMORY_ADAPTER_BUILD_ID = 32'h41485335; // ASCII "AHS5"

localparam integer SOC_SRAM_DEPTH = 1 << 14; // 64 KiB resident monitor
localparam SOC_SRAM_PRELOAD_FILE = "../soc/hazard3-boot-monitor.hex";
localparam integer SOC_SDRAM_CACHE_DEPTH = 512; // 32 KiB, two-way unified
localparam SOC_SDRAM_CACHE_TAG_PRELOAD = "../soc/cache_tags_zero_12f.hex";

`ifdef SDRAM_UNCACHED_FFFC
localparam [31:0] SOC_SDRAM_UNCACHED_LOW_MASK = 32'hfffc0000;
localparam [31:0] SOC_SDRAM_UNCACHED_LOW_BASE = 32'h20000000;
`else
localparam [31:0] SOC_SDRAM_UNCACHED_LOW_MASK = 32'hfe000000;
localparam [31:0] SOC_SDRAM_UNCACHED_LOW_BASE = 32'h20000000;
`endif

localparam [31:0] SOC_VIDEO_APERTURE_BASE = 32'h21c00000;
localparam integer SOC_SDRAM_COLUMN_WIDTH = 9; // 32 MiB IS42S16160

/*
 * Phase 1 is deliberately headless. The APB shim exposes SDRAM readiness and
 * board/memory IDs so the resident monitor can qualify SDRAM and SD boot.
 * All actual video registers read as zero until the GateMate DVI block is
 * added. Doom therefore falls back to its existing headless path after the
 * present timeout, while memory and loader bring-up remain testable.
 */
wire        video_sdram_req_ready;
wire        video_sdram_rsp_valid;
wire [15:0] video_sdram_rsp_rdata;
wire        video_sdram_init_done;
wire        video_apb_psel;
wire        video_apb_penable;
wire        video_apb_pwrite;
wire [15:0] video_apb_paddr;
wire [31:0] video_apb_pwdata;
reg  [31:0] video_apb_prdata;
wire        video_apb_pready = 1'b1;
wire        video_apb_pslverr = 1'b0;

wire [31:0] video_status = {
    27'd0,
    video_sdram_init_done, // bit 4: HAZARD3_VIDEO_STATUS_SDRAM_READY
    4'd0
};

wire [31:0] memory_status = {
    16'h5344,              // native SDR SDRAM marker, ASCII "SD"
`ifdef ULX5M_SYS_CLK_12P5M
    10'd0, 1'b1, // bit 5: PLL absent
`else
    11'd0,
`endif
    video_sdram_init_done, // bit 4: ready
    rst_n_sys,             // bit 3: user clock/reset ready
    clock_ready,            // bit 2: system clock ready
    1'b0,                  // bit 1: initialization error
    video_sdram_init_done  // bit 0: initialization complete
};

`ifdef ULX5M_RESET_RECORDER
// Flight recorder: configuration-initialized, deliberately not CPU-reset.
// Reference-domain sampling catches sustained reset/lock events even if clk_sys stops.
(* async_reg = "true" *) reg [3:0] diag_meta = 0, diag_sync = 0;
reg diag_armed = 0;
reg [3:0] diag_sticky = 0;
wire [3:0] diag_bad = ~diag_sync;
// Saturating event counts; Gray-coded crossings preserve single-bit transitions.
reg [3:0] diag_prev_bad = 0;
reg [5:0] pll_events = 0, cpu_events = 0;
reg [5:0] pll_gray = 0, cpu_gray = 0;
wire [5:0] pll_next = pll_events + 6'd1;
wire [5:0] cpu_next = cpu_events + 6'd1;
// Active-low LEDs: bits 7 and 6 indicate sticky PLL and CPU reset events.
assign led_n = {~diag_sticky[0], ~diag_sticky[3], ~gpio_out[5:0]};
always @(posedge clk25) begin
    diag_prev_bad <= diag_bad;
    if (diag_armed && diag_bad[0] && !diag_prev_bad[0] && pll_events != 6'd63) begin
        pll_events <= pll_next;
        pll_gray <= pll_next ^ (pll_next >> 1);
    end
    if (diag_armed && diag_bad[3] && !diag_prev_bad[3] && cpu_events != 6'd63) begin
        cpu_events <= cpu_next;
        cpu_gray <= cpu_next ^ (cpu_next >> 1);
    end
end
(* async_reg = "true" *) reg [5:0] pll_gmeta = 0, pll_gsync = 0;
(* async_reg = "true" *) reg [5:0] cpu_gmeta = 0, cpu_gsync = 0;
always @(posedge clk_sys) begin
    pll_gmeta <= pll_gray;
    pll_gsync <= pll_gmeta;
    cpu_gmeta <= cpu_gray;
    cpu_gsync <= cpu_gmeta;
end
function [5:0] diag_gray_decode;
    input [5:0] g;
    integer i;
    begin
        diag_gray_decode[5] = g[5];
        for (i = 4; i >= 0; i = i - 1)
            diag_gray_decode[i] = diag_gray_decode[i+1] ^ g[i];
    end
endfunction
wire [5:0] pll_count_read = diag_gray_decode(pll_gsync);
wire [5:0] cpu_count_read = diag_gray_decode(cpu_gsync);
always @(posedge clk25) begin
    diag_meta <= {diagnostic_cpu_rst_n, config_rst_n, btn0_n, clock_ready};
    diag_sync <= diag_meta;
    if (&diag_sync) diag_armed <= 1'b1;
    if (diag_armed) diag_sticky <= diag_sticky | diag_bad;
end
(* async_reg = "true" *) reg [3:0] diag_read_meta = 0, diag_read = 0;
reg [31:0] diag_boots = 0, diag_cause = 0, diag_epc = 0, diag_tval = 0;
reg [31:0] diag_faults = 0;
always @(posedge clk_sys) begin
    diag_read_meta <= diag_sticky;
    diag_read <= diag_read_meta;
    if (rst_n_sys && diagnostic_cpu_rst_n && video_apb_psel &&
        video_apb_penable && video_apb_pwrite) begin
        case (video_apb_paddr[5:2])
        4'hb: diag_boots <= diag_boots + 1'b1;
        4'hc: diag_cause <= video_apb_pwdata;
        4'hd: diag_epc <= video_apb_pwdata;
        4'he: diag_tval <= video_apb_pwdata;
        4'hf: diag_faults <= diag_faults + 1'b1;
        default: ;
        endcase
    end
end

`else
assign led_n = ~gpio_out;
`endif

always @(*) begin
    case (video_apb_paddr[5:2])
    4'h0: video_apb_prdata = video_status;
    4'h7: video_apb_prdata = FPGA_BUILD_ID;
    4'h8: video_apb_prdata = memory_status;
    4'h9: video_apb_prdata = MEMORY_CORE_BUILD_ID;
    4'ha: video_apb_prdata = MEMORY_ADAPTER_BUILD_ID;
`ifdef ULX5M_RESET_RECORDER
    4'hb: video_apb_prdata = diag_boots;
    4'hc: video_apb_prdata = diag_cause;
    4'hd: video_apb_prdata = diag_epc;
    4'he: video_apb_prdata = diag_tval;
    4'hf: video_apb_prdata = diag_faults;
    4'h6: video_apb_prdata = {16'hd1a6, cpu_count_read, pll_count_read, diag_read};
`endif
    default: video_apb_prdata = 32'd0;
    endcase
end

/*
 * Launch SDRAM commands/data on clk_sys edges and present the SDRAM with the
 * opposite clock phase, matching the established Hazard3 ULX3S interface.
 * CC_ODDR is the GateMate output DDR primitive supported by synth_gatemate.
 */
CC_ODDR #(
    .CLK_INV (1'b0)
) sdram_clock_u (
    .D0  (1'b0),
    .D1  (1'b1),
    .CLK (clk_sys),
    .DDR (clk_sys),
    .Q   (sdram_clk)
);

/* Unused optional interfaces from the shared example SoC. */
wire        unused_tdo;
wire        unused_sao_sda_drive_low;
wire        unused_sao_scl_drive_low;
wire        unused_sao_gpio1_o;
wire        unused_sao_gpio1_oe;
wire        unused_sao_gpio2_o;
wire        unused_sao_gpio2_oe;
wire        unused_esp_sao_uart_tx;
wire        unused_esp_sao_uart_tx_oe;
wire [15:0] unused_ddram_a;
wire [2:0]  unused_ddram_ba;
wire        unused_ddram_cas_n;
wire        unused_ddram_cke;
wire        unused_ddram_clk_n;
wire        unused_ddram_clk_p;
wire        unused_ddram_cs_n;
wire [1:0]  unused_ddram_dm;
wire [15:0] unused_ddram_dq;
wire [1:0]  unused_ddram_dqs_n;
wire [1:0]  unused_ddram_dqs_p;
wire        unused_ddram_odt;
wire        unused_ddram_ras_n;
wire        unused_ddram_reset_n;
wire        unused_ddram_we_n;
wire        unused_ddr3_calib_complete;
wire [31:0] unused_ddr3_debug_status;

example_soc #(
    .DTM_TYPE                    ("JTAG"),
    .SRAM_DEPTH                  (SOC_SRAM_DEPTH),
    .SRAM_PRELOAD_FILE           (SOC_SRAM_PRELOAD_FILE),
    .SRAM_HAS_WRITE_BUFFER       (1),
    .CLK_HZ                      (SOC_CLK_HZ),
    .SDRAM_ENABLE                (1),
    .LITEDRAM_ENABLE             (0),
    .ESP_SAO_UART_ENABLE         (0),
    .SD_SPI_ENABLE               (1),
    .SDRAM_COL_WIDTH             (SOC_SDRAM_COLUMN_WIDTH),
    .SDRAM_CACHE_DEPTH           (SOC_SDRAM_CACHE_DEPTH),
    .SDRAM_CACHE_TAG_PRELOAD     (SOC_SDRAM_CACHE_TAG_PRELOAD),
`ifdef HAS_REGISTERED_READ_HITS
    .SDRAM_CACHE_REGISTERED_READ_HITS (1),
`endif
    .SDRAM_UNCACHED_LOW_MASK     (SOC_SDRAM_UNCACHED_LOW_MASK),
    .SDRAM_UNCACHED_LOW_BASE     (SOC_SDRAM_UNCACHED_LOW_BASE),
    .SDRAM_VIDEO_APERTURE_BASE   (SOC_VIDEO_APERTURE_BASE),
    .EXTENSION_M                 (1),
    .EXTENSION_A                 (0),
    .EXTENSION_C                 (1),
    .EXTENSION_ZBA               (1),
    .EXTENSION_ZBB               (1),
    .EXTENSION_ZBC               (0),
    .EXTENSION_ZBS               (1),
    .EXTENSION_ZBKB              (0),
    .EXTENSION_ZIFENCEI          (1),
    .EXTENSION_XH3BEXTM          (0),
    .EXTENSION_XH3PMPM           (0),
    .EXTENSION_XH3POWER          (0),
    .CSR_COUNTER                 (1),
    .MUL_FAST                    (1),
    .MUL_FASTER                  (1),
    .MULH_FAST                   (1),
    .MULDIV_UNROLL               (4),
    .FAST_BRANCHCMP              (1),
    .BRANCH_PREDICTOR            (1)
) soc_u (
    .clk                         (clk_sys),
    .rst_n                       (rst_n_sys),
    .diagnostic_cpu_rst_n         (diagnostic_cpu_rst_n),

    /* Keep the standard DTM in reset until GateMate CPU JTAG is added. */
    .tck                         (1'b0),
    .trst_n                      (1'b0),
    .tms                         (1'b0),
    .tdi                         (1'b0),
    .tdo                         (unused_tdo),

    .uart_tx                     (uart_tx),
    .uart_rx                     (uart_rx),
    .gpio_out                    (gpio_out),
    .gpio_in                     (8'h00),

    .sao_sda_i                   (1'b1),
    .sao_scl_i                   (1'b1),
    .sao_sda_drive_low           (unused_sao_sda_drive_low),
    .sao_scl_drive_low           (unused_sao_scl_drive_low),
    .sao_gpio1_i                 (1'b1),
    .sao_gpio1_o                 (unused_sao_gpio1_o),
    .sao_gpio1_oe                (unused_sao_gpio1_oe),
    .sao_gpio2_i                 (1'b1),
    .sao_gpio2_o                 (unused_sao_gpio2_o),
    .sao_gpio2_oe                (unused_sao_gpio2_oe),
    .esp_sao_uart_rx             (1'b1),
    .esp_sao_uart_tx             (unused_esp_sao_uart_tx),
    .esp_sao_uart_tx_oe          (unused_esp_sao_uart_tx_oe),

    .sd_clk                      (sd_clk),
    .sd_mosi                     (sd_mosi),
    .sd_miso                     (sd_miso),
    .sd_csn                      (sd_csn),

    .sdram_a                     (sdram_a),
    .sdram_ba                    (sdram_ba),
    .sdram_d                     (sdram_d),
    .sdram_dqm                   (sdram_dqm),
    .sdram_cke                   (sdram_cke),
    .sdram_csn                   (sdram_csn),
    .sdram_rasn                  (sdram_rasn),
    .sdram_casn                  (sdram_casn),
    .sdram_wen                   (sdram_wen),

    .litedram_ref_clk            (1'b0),
    .ddram_a                     (unused_ddram_a),
    .ddram_ba                    (unused_ddram_ba),
    .ddram_cas_n                 (unused_ddram_cas_n),
    .ddram_cke                   (unused_ddram_cke),
    .ddram_clk_n                 (unused_ddram_clk_n),
    .ddram_clk_p                 (unused_ddram_clk_p),
    .ddram_cs_n                  (unused_ddram_cs_n),
    .ddram_dm                    (unused_ddram_dm),
    .ddram_dq                    (unused_ddram_dq),
    .ddram_dqs_n                 (unused_ddram_dqs_n),
    .ddram_dqs_p                 (unused_ddram_dqs_p),
    .ddram_odt                   (unused_ddram_odt),
    .ddram_ras_n                 (unused_ddram_ras_n),
    .ddram_reset_n               (unused_ddram_reset_n),
    .ddram_we_n                  (unused_ddram_we_n),
    .ddr3_calib_complete         (unused_ddr3_calib_complete),
    .ddr3_debug_status           (unused_ddr3_debug_status),

    /* No video master in phase 1. */
    .video_sdram_req_valid       (1'b0),
    .video_sdram_req_ready       (video_sdram_req_ready),
    .video_sdram_req_addr        (25'd0),
    .video_sdram_rsp_valid       (video_sdram_rsp_valid),
    .video_sdram_rsp_rdata       (video_sdram_rsp_rdata),
    .video_sdram_init_done       (video_sdram_init_done),

    .video_apb_psel              (video_apb_psel),
    .video_apb_penable           (video_apb_penable),
    .video_apb_pwrite            (video_apb_pwrite),
    .video_apb_paddr             (video_apb_paddr),
    .video_apb_pwdata            (video_apb_pwdata),
    .video_apb_prdata            (video_apb_prdata),
    .video_apb_pready            (video_apb_pready),
    .video_apb_pslverr           (video_apb_pslverr)
);

endmodule
`default_nettype wire
