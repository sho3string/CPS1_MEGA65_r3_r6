`ifdef JTFRAME_SRAM
    output    [16:0]  sram_addr,
    output    [15:0]  sram_din,
    input     [15:0]  sram_dout,
    output            sram_wen,
    output    [ 1:0]  sram_dsn,
    input             sram_ok,
`endif
    input cen_fm2, cen_fm, // 3579544 = 48000000*4808/64473 Hz 
    input cen_oki, // 1000000 = 48000000*1/48 Hz 

    // Audio channels
    output signed [15:0] fm_l,
    output signed [15:0] fm_r,
    output signed [13:0] pcm,
    output [1:0] pcm_rcen,
    // Memory ports
`ifdef JTFRAME_SDRAM_XL
    input   [23:0]  prog_addr,
`elsif JTFRAME_SDRAM_LARGE
    input   [22:0]  prog_addr,
`else
    input   [21:0]  prog_addr,
`endif
    input   [ 7:0]  prog_data,
    input           prog_we,
    input   [ 1:0]  prog_ba,
`ifdef JTFRAME_SDRAM_XL
    input   [26:0]  ioctl_addr,
`else
    input   [25:0]  ioctl_addr,
`endif
    input           prom_we,
`ifdef JTFRAME_HEADER
    input           header,
`endif
`ifdef JTFRAME_IOCTL_RD
    input           ioctl_wr,
    output   [ 7:0] ioctl_din,
    input    [ 7:0] ioctl_dout, `endif
    input           ioctl_ram,
    input           ioctl_cart,
    // Explicit ports
    // Buses to BRAM

    // Buses to SDRAM
    input    [15:0] ram_data,
    output          ram_cs,
    output   [20:1] ram_addr,
    output          ram_we,
    output   [15:0] ram_din,
    output   [ 1:0] ram_dsn,
    input           ram_ok,

    input    [15:0] vram_data,
    output          vram_cs,
    output   [17:1] vram_addr,
    input           vram_ok,

    input    [15:0] main_data,
    output          main_cs,
    output   [21:1] main_addr,
    input           main_ok,

    input    [ 7:0] snd_data,
    output          snd_cs,
    output   [18:0] snd_addr,
    input           snd_ok,

    input    [ 7:0] pcm_data,
    output          pcm_cs,
    output   [17:0] pcm_addr,
    input           pcm_ok,

    input    [31:0] obj_data,
    output   [22:2] obj_addr,
    input           obj_ok,

    input    [31:0] scr_data,
    output          scr_cs,
    output   [22:2] scr_addr,
    input           scr_ok,

    // MEGA65: scroll2 and scroll3 ROM ports (scr_* is scroll1)
    input    [31:0] scr2_data,
    output          scr2_cs,
    output   [22:2] scr2_addr,
    input           scr2_ok,

    input    [31:0] scr3_data,
    output          scr3_cs,
    output   [22:2] scr3_addr,
    input           scr3_ok,

    input    [31:0] star0_data,
    output          star0_cs,
    output   [22:2] star0_addr,
    input           star0_ok,

    input    [31:0] star1_data,
    output          star1_cs,
    output   [22:2] star1_addr,
    input           star1_ok
