/* SPDX-FileCopyrightText: 2026 Jose Tejada Gomez
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Date: 13-1-2020 */
    

// Scroll 1 is 512x512, 8x8 tiles
// Scroll 2 is 1024x1024 16x16 tiles
// Scroll 3 is 2048x2048 32x32 tiles

module jtcps1_scroll(
    input              rst,
    input              clk,
    input              pxl_cen,
    input              flip,

    input      [ 8:0]  vrender, // 1 line ahead of vdump
    input      [ 8:0]  vdump,
    input      [ 8:0]  hdump,
    input              preVB,
    input              VB,
    input              HB,
    input              HS,
    // control registers
    input      [15:0]  hpos1,
    input      [15:0]  vpos1,
    input      [15:0]  hpos2,
    input      [15:0]  vpos2,
    input      [15:0]  hpos3,
    input      [15:0]  vpos3,
    input      [15:0]  hstar0,
    input      [15:0]  vstar0,
    input      [15:0]  hstar1,
    input      [15:0]  vstar1,

    input              start,

    // MEGA65: one tile map port per layer (three tile engines in parallel)
    output     [ 7:0]  tile_addr,
    input      [15:0]  tile_data,
    output     [ 7:0]  tile2_addr,
    input      [15:0]  tile2_data,
    output     [ 7:0]  tile3_addr,
    input      [15:0]  tile3_data,

    // ROM banks
    input      [ 5:0]  game,
    input      [15:0]  bank_offset,
    input      [15:0]  bank_mask,

    // MEGA65: one ROM port per layer: rom_* scroll1, rom2_* scroll2, rom3_* scroll3
    output     [19:0]  rom_addr,    // up to 1 MB
    output             rom_half,    // selects which half to read
    input      [31:0]  rom_data,
    output             rom_cs,
    input              rom_ok,
    output     [19:0]  rom2_addr,
    output             rom2_half,
    input      [31:0]  rom2_data,
    output             rom2_cs,
    input              rom2_ok,
    output     [19:0]  rom3_addr,
    output             rom3_half,
    input      [31:0]  rom3_data,
    output             rom3_cs,
    input              rom3_ok,

    output     [12:0]  star0_addr,
    input      [31:0]  star0_data,
    input              star0_ok,
    output             star0_cs,

    output     [12:0]  star1_addr,
    input      [31:0]  star1_data,
    input              star1_ok,
    output             star1_cs,

    input      [ 3:0]  gfx_en,

    output reg [10:0]  scr1_pxl,
    output reg [10:0]  scr2_pxl,
    output reg [10:0]  scr3_pxl,

    output     [ 6:0]  star0_pxl,
    output     [ 6:0]  star1_pxl,
    input      [ 7:0]  debug_bus
);

// MEGA65: the original core draws scroll1, scroll2 and scroll3 one after the
// other with a single tile engine, which waits for every graphics ROM read.
// From HyperRAM each read is a round trip of about 1 us, so on lines with many
// different tiles the engine ran out of time and the line was cut short.
// Here each layer has its own tile engine and they run at the same time, so
// their ROM reads overlap. Each engine writes only its own line buffer.
reg         pre_start, sub_start, busy;
wire [10:0] buf1_data, buf2_data, buf3_data;
wire [ 8:0] buf1_addr, buf2_addr, buf3_addr;
wire        buf1_wr, buf2_wr, buf3_wr;

reg  [15:0] h1, v1, h2, v2, h3, v3;
wire        done1, done2, done3;
reg  [ 2:0] dn;                         // engines finished on this line

reg         rd_half, wr_half;

wire [ 9:0] addr1 = { rd_half, hdump }; // read
wire [10:0] pre1_pxl, pre2_pxl, pre3_pxl;

wire       wr1 = buf1_wr,
           wr2 = buf2_wr,
           wr3 = buf3_wr;

reg [3:0]  clrsh;
wire       wrclr, pxl_latch;

assign     pxl_latch = pxl_cen; //clrsh[2];
assign     wrclr     = 1'b0; //clrsh[3];

always @(posedge clk, posedge rst) begin
    if ( rst ) clrsh <= 4'b1;
    else begin
        if( pxl_cen || !clrsh[0] ) clrsh <= { clrsh[2:0], clrsh[3] };
    end
end

jtframe_dual_ram #(.DW(11), .AW(10)) u_line1(
    .clk0   ( clk       ),
    .clk1   ( clk       ),
    // Port 0: write
    .data0  ( buf1_data ),
    .addr0  ( { wr_half, buf1_addr ^ {9{flip}} } ),
    .we0    ( wr1       ),
    .q0     (           ),
    // Port 1: read
    .data1  ( ~11'd0    ),
    .addr1  ( addr1     ),
    .we1    ( wrclr     ),
    .q1     ( pre1_pxl  )
);

jtframe_dual_ram #(.DW(11), .AW(10)) u_line2(
    .clk0   ( clk       ),
    .clk1   ( clk       ),
    // Port 0: write
    .data0  ( buf2_data ),
    .addr0  ( { wr_half, buf2_addr ^ {9{flip}} } ),
    .we0    ( wr2       ),
    .q0     (           ),
    // Port 1: read
    .data1  ( ~11'd0    ),
    .addr1  ( addr1     ),
    .we1    ( wrclr     ),
    .q1     ( pre2_pxl  )
);

jtframe_dual_ram #(.DW(11), .AW(10)) u_line3(
    .clk0   ( clk       ),
    .clk1   ( clk       ),
    // Port 0: write
    .data0  ( buf3_data ),
    .addr0  ( { wr_half, buf3_addr ^ {9{flip}} } ),
    .we0    ( wr3       ),
    .q0     (           ),
    // Port 1: read
    .data1  ( ~11'd0    ),
    .addr1  ( addr1     ),
    .we1    ( wrclr     ),
    .q1     ( pre3_pxl  )
);

// Line buffers
always @(posedge clk, posedge rst) begin
    if( rst ) begin
        scr1_pxl <= 11'h1ff;
        scr2_pxl <= 11'h1ff;
        scr3_pxl <= 11'h1ff;
    end else if(pxl_latch) begin
        if( hdump>9'd63 && hdump<9'd448 ) begin // active area
            `ifndef NOSCROLL1
            scr1_pxl <= pre1_pxl;
            `endif
            `ifndef NOSCROLL2
            scr2_pxl <= pre2_pxl;
            `endif
            `ifndef NOSCROLL3
            scr3_pxl <= pre3_pxl;
            `endif
        end else begin
            scr1_pxl <= 11'h1ff;
            scr2_pxl <= 11'h1ff;
            scr3_pxl <= 11'h1ff;
        end
    end
end

reg req_start, last_HB, last_start;
wire pedg_HB = !HB && last_HB;

// Tilemap sequencer (MEGA65: all three engines start together)
wire [2:0] dn_now = dn | { done3, done2, done1 };

always @(posedge clk, posedge rst) begin
    if( rst ) begin
        busy      <= 1'b0;
        dn        <= 3'b0;
        sub_start <= 1'b0;
        pre_start <= 1'b0;
        req_start <= 1'b0;
        last_HB   <= 1'b0;
        last_start<= 1'b0;
        rd_half   <= 1'b0;
        wr_half   <= 1'b1;
        h1 <= 0; v1 <= 0;
        h2 <= 0; v2 <= 0;
        h3 <= 0; v3 <= 0;
    end else begin
        last_HB    <= HB;
        last_start <= start;
        if( start && !last_start ) begin
            rd_half   <= ~wr_half;
        end
        if( pedg_HB && (!preVB || !VB) ) begin
            req_start <= 1'b1;
        end
        pre_start <= 1'b0;
        sub_start <= pre_start;
        if( req_start  && !busy ) begin
            req_start <= 1'b0;
            busy      <= 1'b1;
            dn        <= 3'b0;
            pre_start <= 1'b1;
            h1 <= hpos1; v1 <= vpos1;
            h2 <= hpos2; v2 <= vpos2;
            h3 <= hpos3; v3 <= vpos3;
        end else if( busy && !pre_start && !sub_start ) begin
            dn <= dn_now;
            if( &dn_now ) begin
                busy    <= 1'b0;
                wr_half <= ~wr_half;
            end
        end
    end
end

jtcps1_tilemap u_tilemap1(
    .rst        ( rst           ),
    .clk        ( clk           ),
    .flip       ( flip          ),

    .vrender    ( vrender       ),
    .size       ( 3'b001        ),
    // control registers
    .game       ( game          ),
    .bank_offset( bank_offset   ),
    .bank_mask  ( bank_mask     ),

    .hpos       ( h1            ),
    .vpos       ( v1            ),

    .start      ( sub_start     ),
    .stop       ( pedg_HB       ),
    .done       ( done1         ),

    .tile_addr  ( tile_addr    ),
    .tile_data  ( tile_data    ),

    .rom_addr   ( rom_addr      ),
    .rom_half   ( rom_half      ),
    .rom_data   ( rom_data      ),
    .rom_cs     ( rom_cs        ),
    .rom_ok     ( rom_ok        ),

    .buf_addr   ( buf1_addr     ),
    .buf_wr     ( buf1_wr       ),
    .buf_data   ( buf1_data     )
);

jtcps1_tilemap u_tilemap2(
    .rst        ( rst           ),
    .clk        ( clk           ),
    .flip       ( flip          ),

    .vrender    ( vrender       ),
    .size       ( 3'b010        ),
    // control registers
    .game       ( game          ),
    .bank_offset( bank_offset   ),
    .bank_mask  ( bank_mask     ),

    .hpos       ( h2            ),
    .vpos       ( v2            ),

    .start      ( sub_start     ),
    .stop       ( pedg_HB       ),
    .done       ( done2         ),

    .tile_addr  ( tile2_addr    ),
    .tile_data  ( tile2_data    ),

    .rom_addr   ( rom2_addr      ),
    .rom_half   ( rom2_half      ),
    .rom_data   ( rom2_data      ),
    .rom_cs     ( rom2_cs        ),
    .rom_ok     ( rom2_ok        ),

    .buf_addr   ( buf2_addr     ),
    .buf_wr     ( buf2_wr       ),
    .buf_data   ( buf2_data     )
);

jtcps1_tilemap u_tilemap3(
    .rst        ( rst           ),
    .clk        ( clk           ),
    .flip       ( flip          ),

    .vrender    ( vrender       ),
    .size       ( 3'b100        ),
    // control registers
    .game       ( game          ),
    .bank_offset( bank_offset   ),
    .bank_mask  ( bank_mask     ),

    .hpos       ( h3            ),
    .vpos       ( v3            ),

    .start      ( sub_start     ),
    .stop       ( pedg_HB       ),
    .done       ( done3         ),

    .tile_addr  ( tile3_addr    ),
    .tile_data  ( tile3_data    ),

    .rom_addr   ( rom3_addr      ),
    .rom_half   ( rom3_half      ),
    .rom_data   ( rom3_data      ),
    .rom_cs     ( rom3_cs        ),
    .rom_ok     ( rom3_ok        ),

    .buf_addr   ( buf3_addr     ),
    .buf_wr     ( buf3_wr       ),
    .buf_data   ( buf3_data     )
);

jtcps1_stars u_star0(
    .rst            ( rst         ),
    .clk            ( clk         ),
    .pxl_cen        ( pxl_cen     ),
    .HS             ( HS          ),
    .VB             ( VB          ),
    .flip           ( flip        ),
    .vdump          ( vdump       ),
    .hdump          ( hdump       ),
    .hpos           ( hstar0[8:0] ),
    .vpos           ( vstar0[8:0] ),
    .rom_cs         ( star0_cs    ),
    .rom_addr       ( star0_addr  ),
    .rom_ok         ( star0_ok    ),
    .rom_data       ( star0_data  ),
    .pxl            ( star0_pxl   ),
    .debug_bus      ( debug_bus   )
);

jtcps1_stars u_star1(
    .rst            ( rst         ),
    .clk            ( clk         ),
    .pxl_cen        ( pxl_cen     ),
    .HS             ( HS          ),
    .VB             ( VB          ),
    .flip           ( flip        ),
    .vdump          ( vdump       ),
    .hdump          ( hdump       ),
    .hpos           ( hstar1[8:0] ),
    .vpos           ( vstar1[8:0] ),
    .rom_cs         ( star1_cs    ),
    .rom_addr       ( star1_addr  ),
    .rom_ok         ( star1_ok    ),
    .rom_data       ( star1_data  ),
    .pxl            ( star1_pxl   ),
    .debug_bus      ( debug_bus   )
);

endmodule
