import sys; sys.path.insert(0,'/private/tmp/claude-501/s/295853787553/scratchpad/rca2_rest/tools')
from patch import patch
patch('h_i2c_slave_combined_s5',[("      state  <= S_ADDR;\n      bitcnt <= 4'd0;","      state  <= S_ADDR;\n      bitcnt <= 4'd15;"),("        if (bitcnt < 4'd7) begin\n          bitcnt <= bitcnt + 4'd1;","        if (bitcnt == 4'd15) bitcnt <= 4'd0; else if (bitcnt < 4'd7) begin\n          bitcnt <= bitcnt + 4'd1;")])
patch('h_i2c_slave_prose_s3',[("sda_o <= ~(addr_phase & ~match);","sda_o <= (addr_phase & ~match);")])
patch('h_i2c_slave_wave_s1',[("sda_o <= ~(is_addr & (sr[7:1] != 7'h3C));","sda_o <= (is_addr & (sr[7:1] != 7'h3C));")])
patch('h_i2c_slave_wave_s15',[("if (scl_rise && cnt < 4'd8) begin","if (scl_rise && cnt == 4'd8) cnt <= 4'd9; else if (scl_rise && cnt < 4'd8) begin")])
patch('s_i2c_slave_wave_c3s3',[("if (state == ST_WDATA) begin","if (state == ST_WDATA || state == ST_WPTR) begin")])
patch('h_i2c_slave_prose_s16',[("              end else begin             // master not acknowledged\n                state <= S_IDLE;","              end else begin             // master not acknowledged\n                state <= S_IDLE; ptr <= ptr + 8'd1;")])
