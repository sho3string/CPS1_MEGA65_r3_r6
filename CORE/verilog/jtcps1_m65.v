/*  MEGA65 wrapper for Jotego's jtcps1_game (Capcom CPS1, here Street Fighter II)

    This is the MEGA65 counterpart of the jtcps1_game_sdram.v file that JTFRAME
    generates from cores/cps1/cfg/mem.yaml for MiSTer. It instantiates the game
    with the memories that fit in BRAM, generates the clock enables, plays the
    64-byte MRA header into the game, and exposes the ROM buses that live in
    HyperRAM (68000 program, graphics) so that main.vhd can serve them.

    Clocks (same MMCM, so related):
        clk    96 MHz   video, graphics engines, ROM buses (JTFRAME_SDRAM96)
        clk48  48 MHz   68000, Z80, YM2151, OKI (JTFRAME_CLK48)
        dn_clk          QNICE clock, ROM download only

    In BRAM (this file):
        68000 work RAM 64 kB (clk48), Z80 ROM 64 kB and OKI samples 256 kB
        (written from QNICE, read on clk48). Video RAM is in BRAM inside
        jtcps1_vram (macro CPS_VRAM).

    In HyperRAM (main.vhd): 68000 ROM (main_*) and graphics (obj_*, scr*_*).
    Each scroll layer has its own graphics bus (scr_ scroll1, scr2_, scr3_):
    the three tile engines run in parallel (MEGA65 change in jtcps1_scroll).
    The star layers are not used by SF2, so star*_ok follows star*_cs with zero data.

    ROM buses follow the JTFRAME conventions: the game raises *_cs with a stable
    address and waits for *_ok, which must only be high while the data belongs
    to the current address.

    Macros: set in the Vivado project (see CORE-R3.xpr), as derived from
    `jtframe cfgstr cps1 --target mister`.

    SPDX-License-Identifier: GPL-3.0-or-later
*/

`timescale 1ns/1ps

module jtcps1_m65(
    input             rst,          // synchronous to clk
    input             clk,          // 96 MHz
    input             rst48,        // synchronous to clk48
    input             clk48,        // 48 MHz

    // Video
    output reg        pxl_cen,
    output reg        pxl2_cen,
    output     [ 7:0] red,
    output     [ 7:0] green,
    output     [ 7:0] blue,
    output            LHBL,
    output            LVBL,
    output            HS,
    output            VS,

    // Audio, clk48 domain
    output reg signed [15:0] snd_left,
    output reg signed [15:0] snd_right,

    // Cabinet inputs, all active low like in JTFRAME
    input      [ 1:0] cab_1p,       // start buttons
    input      [ 1:0] coin,
    input      [ 9:0] joystick1,    // {b6,b5,b4,b3,b2,b1,up,down,left,right}
    input      [ 9:0] joystick2,
    input             service,
    input             dip_test,
    input             dip_pause,
    input      [23:0] dipsw,        // {DSWC, DSWB, DSWA}
    input             turbo,        // 68000 at full speed (JTFRAME OSD option)
    output            dip_flip,

    // ROM download from QNICE (dn_clk domain): byte offset within the file
    input             dn_clk,
    input      [17:0] dn_addr,
    input      [ 7:0] dn_data,
    input             dn_snd_we,    // Z80 ROM,  64 kB
    input             dn_pcm_we,    // OKI ROM, 256 kB
    input             dn_hdr_we,    // 64-byte JTFRAME header (sf2_cfg.rom)

    // 68000 ROM, 16-bit words (HyperRAM)
    output     [21:1] main_addr,
    output            main_cs,
    input      [15:0] main_data,
    input             main_ok,

    // Graphics ROM, 32-bit reads (HyperRAM). obj has no cs: always selected
    output     [22:2] obj_addr,
    input      [31:0] obj_data,
    input             obj_ok,
    output     [22:2] scr_addr,
    output            scr_cs,
    input      [31:0] scr_data,
    input             scr_ok,
    output     [22:2] scr2_addr,
    output            scr2_cs,
    input      [31:0] scr2_data,
    input             scr2_ok,
    output     [22:2] scr3_addr,
    output            scr3_cs,
    input      [31:0] scr3_data,
    input             scr3_ok
);

// ---------------------------------------------------------------------------
// Clock enables
// ---------------------------------------------------------------------------

// Pixel clock 8 MHz = 96/12 (jtframe_pxlcen with JTFRAME_PXLCLK=8, SDRAM96)
reg [3:0] pxl_cnt = 0;
always @(posedge clk) begin
    pxl_cnt  <= pxl_cnt==4'd11 ? 4'd0 : pxl_cnt+4'd1;
    pxl2_cen <= pxl_cnt==4'd5 || pxl_cnt==4'd11;
    pxl_cen  <= pxl_cnt==4'd11;
end

// YM2151 3.579544 MHz = 48 MHz * 4808/64473, cen_fm2 is half of it. OKI 1 MHz.
wire cen_fm, cen_fm2;
reg  cen_oki = 0;
reg  [5:0] oki_cnt = 0;

jtframe_frac_cen #(.W(2),.WC(16)) u_cen_fm(
    .rst    ( rst48             ),
    .clk    ( clk48             ),
    .n      ( 16'd4808          ),
    .m      ( 16'd64473         ),
    .cen    ( { cen_fm2, cen_fm } ),
    .cenb   (                   )
);

always @(posedge clk48) begin
    oki_cnt <= oki_cnt==6'd47 ? 6'd0 : oki_cnt+6'd1;
    cen_oki <= oki_cnt==6'd47;
end

// ---------------------------------------------------------------------------
// Header: QNICE stores the 64 bytes, then they are played into the game as
// JTFRAME ioctl writes with header=1. CPS-B takes bytes 8-39 through a shift
// register without reset, so the bytes are played exactly once per reset,
// with the game held in reset meanwhile. A finished download also starts a
// playback (the framework resets the core after loading as well).
// ---------------------------------------------------------------------------

reg  [7:0] hdr_mem[0:63];
reg        hdr_done_dn = 0;          // dn_clk: last header byte written

always @(posedge dn_clk) begin
    if( dn_hdr_we ) begin
        hdr_mem[ dn_addr[5:0] ] <= dn_data;
        hdr_done_dn <= dn_addr[5:0]==6'd63;
    end
end

reg  [2:0] hdr_done_s = 0;
reg        rst_l = 1;
reg        hdr_play = 0;
reg  [7:0] hdr_cnt = 0;              // {byte address, phase}
reg        hdr_wr = 0;
reg  [5:0] hdr_addr = 0;
reg  [7:0] hdr_dout = 0;

always @(posedge clk) begin
    hdr_done_s <= { hdr_done_s[1:0], hdr_done_dn };
    rst_l      <= rst;
    if( (rst_l && !rst) || (hdr_done_s[1] && !hdr_done_s[2]) ) begin
        hdr_play <= 1;
        hdr_cnt  <= 0;
    end else if( hdr_play ) begin
        hdr_cnt  <= hdr_cnt + 8'd1;
        if( hdr_cnt==8'hFF ) hdr_play <= 0;
    end
    // each byte: 2 cycles of write, 2 cycles idle (CPS-B detects edges)
    hdr_addr <= hdr_cnt[7:2];
    hdr_dout <= hdr_mem[ hdr_cnt[7:2] ];
    hdr_wr   <= hdr_play && !hdr_cnt[1];
end

reg rst_game = 1, rst48_game = 1;

always @(posedge clk  ) rst_game   <= rst | hdr_play;
always @(posedge clk48) rst48_game <= rst48 | rst_game;

// ---------------------------------------------------------------------------
// The game
// ---------------------------------------------------------------------------

// Work RAM bus (clk48 domain, 68000)
wire [20:1] ram_addr;
wire [15:0] ram_din, ram_data;
wire [ 1:0] ram_dsn;
wire        ram_cs, ram_we, ram_ok;
// VRAM bus is unused with CPS_VRAM
wire [17:1] vram_addr;
wire        vram_cs;
// Sound buses (clk48)
wire [18:0] snd_addr;
wire [ 7:0] snd_data;
wire        snd_cs, snd_ok;
wire [17:0] pcm_addr;
wire [ 7:0] pcm_data;
wire        pcm_cs, pcm_ok;
// Star layers
wire [22:2] star0_addr, star1_addr;
wire        star0_cs, star1_cs;
wire signed [15:0] fm_l, fm_r;
wire signed [13:0] pcm;
wire [ 1:0] pcm_rcen;

jtcps1_game u_game(
    .rst        ( rst_game      ),
    .clk        ( clk           ),
    .rst24      ( rst_game      ),
    .clk24      ( 1'b0          ),
    .rst48      ( rst48_game    ),
    .clk48      ( clk48         ),
    .rst96      ( rst_game      ),
    .clk96      ( clk           ),
    .pxl2_cen   ( pxl2_cen      ),
    .pxl_cen    ( pxl_cen       ),
    .red        ( red           ),
    .green      ( green         ),
    .blue       ( blue          ),
    .LHBL       ( LHBL          ),
    .LVBL       ( LVBL          ),
    .HS         ( HS            ),
    .VS         ( VS            ),
    // cabinet I/O
    .cab_1p     ( { 2'b11, cab_1p } ),
    .coin       ( { 2'b11, coin   } ),
    .joystick1  ( joystick1     ),
    .joystick2  ( joystick2     ),
    .joystick3  ( 10'h3ff       ),
    .joystick4  ( 10'h3ff       ),
    .dial_x     ( 2'd0          ),
    .dial_y     ( 2'd0          ),
    .joyana_l1  ( 16'd0         ), .joyana_l2 ( 16'd0 ),
    .joyana_l3  ( 16'd0         ), .joyana_l4 ( 16'd0 ),
    .joyana_r1  ( 16'd0         ), .joyana_r2 ( 16'd0 ),
    .joyana_r3  ( 16'd0         ), .joyana_r4 ( 16'd0 ),
    .snd_en     ( 6'h3f         ),
    .snd_vol    ( 8'hff         ),
    // DIP switches. status[5] is JTFRAME's turbo bit outside MiSTer
    .status     ( { 26'd0, turbo, 5'd0 } ),
    .dipsw      ( { 8'd0, dipsw } ),
    .dip_pause  ( dip_pause     ),
    .dip_test   ( dip_test      ),
    .service    ( service       ),
    .tilt       ( 1'b1          ),
    .dip_flip   ( dip_flip      ),
    .dip_fxlevel( 2'd2          ),
    .gfx_en     ( 4'hf          ),
    .debug_bus  ( 8'd0          ),
    .debug_view (               ),
    // Sound
    .cen_fm2    ( cen_fm2       ),
    .cen_fm     ( cen_fm        ),
    .cen_oki    ( cen_oki       ),
    .fm_l       ( fm_l          ),
    .fm_r       ( fm_r          ),
    .pcm        ( pcm           ),
    .pcm_rcen   ( pcm_rcen      ),
    // Download: only the header goes through the game
    .prog_addr  ( 22'd0         ),
    .prog_data  ( 8'd0          ),
    .prog_we    ( 1'b0          ),
    .prog_ba    ( 2'd0          ),
    .ioctl_addr ( { 20'd0, hdr_addr } ),
    .prom_we    ( 1'b0          ),
    .header     ( hdr_play      ),
    .ioctl_wr   ( hdr_wr        ),
    .ioctl_din  (               ),
    .ioctl_dout ( hdr_dout      ),
    .ioctl_ram  ( 1'b0          ),
    .ioctl_cart ( 1'b0          ),
    // Memory buses
    .ram_data   ( ram_data      ),
    .ram_cs     ( ram_cs        ),
    .ram_addr   ( ram_addr      ),
    .ram_we     ( ram_we        ),
    .ram_din    ( ram_din       ),
    .ram_dsn    ( ram_dsn       ),
    .ram_ok     ( ram_ok        ),

    .vram_data  ( 16'd0         ),
    .vram_cs    ( vram_cs       ),
    .vram_addr  ( vram_addr     ),
    .vram_ok    ( 1'b0          ),

    .main_data  ( main_data     ),
    .main_cs    ( main_cs       ),
    .main_addr  ( main_addr     ),
    .main_ok    ( main_ok       ),

    .snd_data   ( snd_data      ),
    .snd_cs     ( snd_cs        ),
    .snd_addr   ( snd_addr      ),
    .snd_ok     ( snd_ok        ),

    .pcm_data   ( pcm_data      ),
    .pcm_cs     ( pcm_cs        ),
    .pcm_addr   ( pcm_addr      ),
    .pcm_ok     ( pcm_ok        ),

    .obj_data   ( obj_data      ),
    .obj_addr   ( obj_addr      ),
    .obj_ok     ( obj_ok        ),

    .scr_data   ( scr_data      ),
    .scr_cs     ( scr_cs        ),
    .scr_addr   ( scr_addr      ),
    .scr_ok     ( scr_ok        ),

    .scr2_data  ( scr2_data     ),
    .scr2_cs    ( scr2_cs       ),
    .scr2_addr  ( scr2_addr     ),
    .scr2_ok    ( scr2_ok       ),

    .scr3_data  ( scr3_data     ),
    .scr3_cs    ( scr3_cs       ),
    .scr3_addr  ( scr3_addr     ),
    .scr3_ok    ( scr3_ok       ),

    .star0_data ( 32'd0         ),
    .star0_cs   ( star0_cs      ),
    .star0_addr ( star0_addr    ),
    .star0_ok   ( star0_cs      ),

    .star1_data ( 32'd0         ),
    .star1_cs   ( star1_cs      ),
    .star1_addr ( star1_addr    ),
    .star1_ok   ( star1_cs      )
);

// ---------------------------------------------------------------------------
// BRAM memories (clk48). *_ok is high once the BRAM output belongs to the
// current address (one clock after the address was seen).
// ---------------------------------------------------------------------------

// 68000 work RAM, 64 kB (FF0000-FFFFFF)
reg  [15:1] ram_aq;
reg         ram_wq, ram_vq;
wire [ 1:0] ram_bwe = {2{ram_cs & ram_we}} & ~ram_dsn;

always @(posedge clk48) begin
    ram_aq <= ram_addr[15:1];
    ram_wq <= ram_we;
    ram_vq <= ram_cs & ~rst48_game;
end
assign ram_ok = ram_cs & ram_vq && ram_aq==ram_addr[15:1] && ram_wq==ram_we;

jtframe_ram16 #(.AW(15)) u_wram(
    .clk    ( clk48         ),
    .data   ( ram_din       ),
    .addr   ( ram_addr[15:1]),
    .we     ( ram_bwe       ),
    .q      ( ram_data      )
);

// Z80 ROM, 64 kB
reg  [15:0] snd_aq;
reg         snd_vq;
always @(posedge clk48) begin
    snd_aq <= snd_addr[15:0];
    snd_vq <= snd_cs;
end
assign snd_ok = snd_cs & snd_vq && snd_aq==snd_addr[15:0];

jtframe_dual_ram #(.DW(8),.AW(16)) u_snd(
    .clk0   ( clk48         ),
    .data0  ( 8'd0          ),
    .addr0  ( snd_addr[15:0]),
    .we0    ( 1'b0          ),
    .q0     ( snd_data      ),
    .clk1   ( dn_clk        ),
    .data1  ( dn_data       ),
    .addr1  ( dn_addr[15:0] ),
    .we1    ( dn_snd_we     ),
    .q1     (               )
);

// OKI samples, 256 kB
reg  [17:0] pcm_aq;
reg         pcm_vq;
always @(posedge clk48) begin
    pcm_aq <= pcm_addr;
    pcm_vq <= pcm_cs;
end
assign pcm_ok = pcm_cs & pcm_vq && pcm_aq==pcm_addr;

jtframe_dual_ram #(.DW(8),.AW(18)) u_pcm(
    .clk0   ( clk48         ),
    .data0  ( 8'd0          ),
    .addr0  ( pcm_addr      ),
    .we0    ( 1'b0          ),
    .q0     ( pcm_data      ),
    .clk1   ( dn_clk        ),
    .data1  ( dn_data       ),
    .addr1  ( dn_addr       ),
    .we1    ( dn_pcm_we     ),
    .q1     (               )
);

// ---------------------------------------------------------------------------
// Audio mix (clk48): Jotego's jtframe_rcmix with the settings that JTFRAME
// generates for CPS1 on MiSTer (jtcps1_game_sdram.v): FM through a 7.4 kHz
// pole, gain 0.44; OKI through 4.1/4.2 kHz poles (PCB type 88617A,
// dipsw[24]=0) or a single 4.1 kHz pole (89626A), gain 1.98; a 19.9 kHz
// global pole; 192 kHz output rate. Global gain 1.0.
// ---------------------------------------------------------------------------

wire        snd_sample;
wire [31:0] snd_mixed;

jtframe_rcmix #(
    .W0     ( 16 ),
    .W1     ( 14 ),
    .STEREO0( 1  ),
    .STEREO1( 0  ),
    .STEREO2( 0  ),
    .STEREO3( 0  ),
    .STEREO4( 0  ),
    .STEREO5( 0  ),
    .STEREO ( 1  ),
    .FRACW  ( 9  ), .FRACN( 1 ), .FRACM( 250 )   // 48 MHz / 250 = 192 kHz
) u_rcmix(
    .rst    ( rst48     ),
    .clk    ( clk48     ),
    .mute   ( 1'b0      ),
    .sample ( snd_sample),
    .ch_en  ( 6'h3f     ),
    .gpole  ( 15'h3F66  ),                       // 19894 Hz
    .ch0    ( { fm_l, fm_r } ),
    .ch1    ( pcm       ),
    .ch2    ( 16'd0     ),
    .ch3    ( 16'd0     ),
    .ch4    ( 16'd0     ),
    .ch5    ( 16'd0     ),
    .p0     ( { 15'h00, 15'h6429 } ),            // 7420 Hz
    .p1     ( pcm_rcen[0] ? { 15'h00, 15'h7D01 } :
              pcm_rcen[1] ? { 15'h6F8E, 15'h6FF3 } : 30'h0 ),   // 4081 Hz, 4188 Hz
    .p2     ( 30'h0     ),
    .p3     ( 30'h0     ),
    .p4     ( 30'h0     ),
    .p5     ( 30'h0     ),
    .g0     ( 8'h38     ),                       // 0.44 FM
    .g1     ( 8'hFE     ),                       // 1.98 OKI
    .g2     ( 8'h00     ),
    .g3     ( 8'h00     ),
    .g4     ( 8'h00     ),
    .g5     ( 8'h00     ),
    .gain   ( 8'h80     ),                       // 1.0
    .mixed  ( snd_mixed ),
    .peak   (           ),
    .vu     (           )
);

always @(posedge clk48) begin
    snd_left  <= snd_mixed[31:16];
    snd_right <= snd_mixed[15: 0];
end

endmodule
