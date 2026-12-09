import sys; sys.path.insert(0,'/private/tmp/claude-501/s/295853787553/scratchpad/rca2_rest/tools')
from patch import patch
patch('h_uart_fifo_wave_s5',[("{1'b0, tsh[7:1]}","{1'b1, tsh[7:1]}"),("push <= 1'b1;","push <= 1'b1; rst_st <= R_IDLE;")],out='h_uart_fifo_wave_s5_both')
