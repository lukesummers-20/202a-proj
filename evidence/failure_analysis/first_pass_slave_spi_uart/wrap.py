import sys,re
src,dst,spcr=sys.argv[1:4]
t=open(src).read()
assert len(re.findall(r'module\s+spi_master\b',t))==1
t=re.sub(r'module\s+spi_master\b','module spi_master_inner',t)
t+='''
module spi_master (input logic clk_i, input logic rst_i, input logic cyc_i, input logic stb_i, input logic [1:0] adr_i,
 input logic we_i, input logic [7:0] dat_i, output logic [7:0] dat_o, output logic ack_o, output logic inta_o,
 output logic sck_o, output logic mosi_o, input logic miso_i);
 logic mosi_int; logic sck_d, mosi_d, hold_r, held_r;
 spi_master_inner u(.clk_i,.rst_i,.cyc_i,.stb_i,.adr_i,.we_i,.dat_i,.dat_o,.ack_o,.inta_o,.sck_o,.mosi_o(mosi_int),.miso_i);
 wire cpha = u.%s[2]; wire cpol = u.%s[3];
 wire trailing_now = (sck_o==cpol) && (sck_d!=cpol);
 wire held = trailing_now ? mosi_d : held_r;
 assign mosi_o = (cpha && (trailing_now || (hold_r && sck_o==cpol))) ? held : mosi_int;
 always_ff @(posedge clk_i or negedge rst_i) if (!rst_i) begin sck_d<=0; mosi_d<=0; hold_r<=0; held_r<=0; end else begin
   sck_d<=sck_o; mosi_d<=mosi_o; held_r<=held;
   if (sck_o!=cpol) hold_r<=0; else if (trailing_now) hold_r<=1; end
endmodule
''' % (spcr,spcr)
open(dst,'w').write(t)
