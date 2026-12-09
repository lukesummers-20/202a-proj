| problem | class | ref runs pass | mutants killed | distinct first asserts | sims agree | status |
|---|---|---|---|---|---|---|
| i2c_master | fsm | 2/2 | 12/12 | 12 | 13/13 | OK |
| i2c_slave | fsm | 2/2 | 8/8 | 8 | 9/9 | OK |
| prio_enc8 | combinational | 4/4 | 4/4 | 4 | 6/6 | OK |
| spi_master | fsm | 2/2 | 10/10 | 11 | 11/11 | OK |
| spi_slave_rx | fsm | 4/4 | 5/5 | 4 | 7/7 | OK |
| sync_fifo | datapath | 4/4 | 8/8 | 10 | 10/10 | OK |
| uart_fifo | fsm | 2/2 | 8/8 | 8 | 9/9 | OK |

Simulators: icarus, verilator. 55/55 mutants killed.
