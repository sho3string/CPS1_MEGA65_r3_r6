/* SPDX-FileCopyrightText: 2026 Jose Tejada Gomez
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Date: 29-3-2025 */

module jtcps1_header(
    input            clk,
                     header, prog_we,
    
    output reg       pang3=0,
    output reg [1:0] joymode=0,
    input      [5:0] prog_addr,
    input      [7:0] prog_data
);

always @(posedge clk) begin
    if( header && prog_addr[5:0]==39 && prog_we )
        pang3 <= prog_data[7];
    if( header && prog_addr[5:0]==40 && prog_we )
        joymode <= prog_data[1:0];
end

endmodule
