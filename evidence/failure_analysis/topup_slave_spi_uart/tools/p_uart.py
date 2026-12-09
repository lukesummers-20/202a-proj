import sys; sys.path.insert(0,'/private/tmp/claude-501/s/295853787553/scratchpad/rca2_rest/tools')
from patch import patch
def pre(name, anchor, stmt, extra=[]):
    patch(name, [(anchor, stmt+' '+anchor)]+extra)
pre('h_uart_fifo_combined_s10',"if (rx_cyc == 6'd63) begin","if (rx_cyc == 6'd31 && rx_bit == 4'd9) rx_busy <= 1'b0;")
pre('h_uart_fifo_prose_s15',"if (rx_tick == 6'd63) begin","if (rx_tick == 6'd31 && rx_bit == 4'd9) rx_state <= S_IDLE;")
pre('h_uart_fifo_table_s1',"if (rx_clk == 6'd63) begin","if (rx_clk == 6'd31 && rx_bit == 4'd9) rx_state <= RX_IDLE;")
pre('h_uart_fifo_table_s6',"if (rcnt == 6'd63) begin","if (rcnt == 6'd31 && ridx == 4'd9) rx_st <= R_IDLE;")
pre('h_uart_fifo_wave_s7',"if (rcnt == 6'd63) begin","if (rcnt == 6'd31 && ridx == 4'd9) rx_st <= RX_IDLE;",[("(rcnt == 6'd63) && (ridx == 4'd9)","(rcnt == 6'd31) && (ridx == 4'd9)")])
pre('h_uart_fifo_wave_s9',"if (rx_tick == 6'd63) begin","if (rx_tick == 6'd31 && rx_bit == 4'd9) rx_state <= RX_IDLE;")
patch('h_uart_fifo_wave_s15',[("if (rclk == 6'd31) begin","if (rclk == 6'd31) begin if (rbit == 4'd9) rx_st <= R_IDLE;")])
patch('h_uart_fifo_wave_s5',[("{1'b0, tsh[7:1]}","{1'b1, tsh[7:1]}")])
patch('h_uart_fifo_wave_s18',[("(rx_nb == 4'd9) && (rxs == 1'b1)","(rx_nb == 4'd9) && (rxs == 1'b1) && (rx_cnt != 3'd4)")])
