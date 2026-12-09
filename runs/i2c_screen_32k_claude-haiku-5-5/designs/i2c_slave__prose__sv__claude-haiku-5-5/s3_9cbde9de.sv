module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    // ------------------------------------------------------------------
    // Input synchronisation and glitch filtering
    // ------------------------------------------------------------------
    logic scl_ff1, scl_ff2, sda_ff1, sda_ff2;
    logic scl_s, sda_s;          // filtered (stable) line levels
    logic scl_d, sda_d;          // previous filtered levels
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_ff1  <= 1'b1;
            scl_ff2  <= 1'b1;
            sda_ff1  <= 1'b1;
            sda_ff2  <= 1'b1;
            scl_s    <= 1'b1;
            sda_s    <= 1'b1;
            scl_d    <= 1'b1;
            sda_d    <= 1'b1;
            scl_cnt  <= 3'd0;
            sda_cnt  <= 3'd0;
        end else begin
            scl_ff1 <= scl;
            scl_ff2 <= scl_ff1;
            sda_ff1 <= sda_i;
            sda_ff2 <= sda_ff1;
            scl_d   <= scl_s;
            sda_d   <= sda_s;

            // A level change is accepted only after 5 consecutive differing samples
            if (scl_ff2 == scl_s) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_s   <= scl_ff2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_ff2 == sda_s) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_s   <= sda_ff2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    // ------------------------------------------------------------------
    // Bus event detection
    // ------------------------------------------------------------------
    logic ev_start, ev_stop, ev_rise, ev_fall;

    always_comb begin
        ev_rise  = scl_s & ~scl_d;
        ev_fall  = ~scl_s & scl_d;
        ev_start = scl_s & sda_d & ~sda_s;
        ev_stop  = scl_s & ~sda_d & sda_s;
    end

    // ------------------------------------------------------------------
    // Protocol state
    // ------------------------------------------------------------------
    typedef enum logic [2:0] {
        S_IDLE,   // waiting for START (ignores everything else)
        S_RX,     // receiving 8 bits (address or data)
        S_RXD,    // byte complete, waiting for SCL fall to drive ACK
        S_ACKS,   // our ACK bit on the bus, waiting for SCL fall to release
        S_TX,     // transmitting 8 bits
        S_TXA,    // 8 bits sent, waiting for SCL fall to release
        S_TXACK   // waiting for master ACK/NACK sample on SCL rise
    } state_t;

    state_t     state;
    logic [7:0] sh;         // receive shift register
    logic [7:0] txd;        // byte being transmitted
    logic [7:0] ptr;        // register pointer
    logic [2:0] cnt;        // bit counter
    logic       is_addr;    // current byte is the address byte
    logic       addr_match; // address matched 0x3C
    logic       rw;         // direction bit of address byte
    logic       ptr_next;   // next received write byte is the pointer byte

    logic [7:0] rx_byte;
    logic [7:0] rd_val;

    always_comb begin
        rx_byte = {sh[6:0], sda_s};
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            sh         <= 8'h00;
            txd        <= 8'h00;
            ptr        <= 8'h00;
            cnt        <= 3'd0;
            is_addr    <= 1'b0;
            addr_match <= 1'b0;
            rw         <= 1'b0;
            ptr_next   <= 1'b0;
            reg0_o     <= 8'h00;
            reg1_o     <= 8'h00;
            reg2_o     <= 8'h00;
            reg3_o     <= 8'h00;
        end else if (ev_start) begin
            state    <= S_RX;
            is_addr  <= 1'b1;
            cnt      <= 3'd0;
            sda_o    <= 1'b1;
        end else if (ev_stop) begin
            state    <= S_IDLE;
            sda_o    <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_RX: begin
                    if (ev_rise) begin
                        sh <= rx_byte;
                        if (cnt == 3'd7) begin
                            state <= S_RXD;
                            if (is_addr) begin
                                addr_match <= (rx_byte[7:1] == 7'h3C);
                                rw         <= rx_byte[0];
                            end else if (ptr_next) begin
                                ptr      <= rx_byte;
                                ptr_next <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= rx_byte;
                                    8'd1: reg1_o <= rx_byte;
                                    8'd2: reg2_o <= rx_byte;
                                    8'd3: reg3_o <= rx_byte;
                                    default: ;
                                endcase
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                S_RXD: begin
                    if (ev_fall) begin
                        if (is_addr && !addr_match) begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end else begin
                            sda_o <= 1'b0;
                            state <= S_ACKS;
                        end
                    end
                end

                S_ACKS: begin
                    if (ev_fall) begin
                        cnt     <= 3'd0;
                        is_addr <= 1'b0;
                        if (is_addr) begin
                            if (rw) begin
                                txd   <= rd_val;
                                sda_o <= rd_val[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                sda_o    <= 1'b1;
                                ptr_next <= 1'b1;
                                state    <= S_RX;
                            end
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (ev_rise) begin
                        if (cnt == 3'd7) begin
                            state <= S_TXA;
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end else if (ev_fall) begin
                        sda_o <= txd[~cnt];
                    end
                end

                S_TXA: begin
                    if (ev_fall) begin
                        sda_o <= 1'b1;
                        state <= S_TXACK;
                    end
                end

                S_TXACK: begin
                    if (ev_rise) begin
                        if (sda_s == 1'b0) begin
                            txd   <= rd_val;
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd0;
                            state <= S_TX;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
