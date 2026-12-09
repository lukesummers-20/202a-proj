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

    typedef enum logic [2:0] {
        S_IDLE,   // not addressed / waiting for START
        S_RXB,    // receiving a byte (8 bits)
        S_ACKD,   // waiting for fall before ack bit: drive ACK
        S_ACKW,   // ack pulse; release on following fall
        S_TXB,    // sending a byte
        S_MACK    // waiting for master ack bit
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    logic [3:0] bitcnt;
    logic [7:0] rxsh, txsh, ptr;
    logic       addr_ph, ptr_ph, rd, mack;

    logic scl_rise, scl_fall, sda_fall, sda_rise, start_c, stop_c;
    logic [7:0] rx_byte, rd_val;

    // Input synchronization and glitch filtering:
    // a level change is accepted only after 5 consecutive clk samples.
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end

            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    // Edge and condition detection on filtered signals
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        sda_fall = ~sda_f & sda_p;
        sda_rise = sda_f & ~sda_p;
        start_c  = sda_fall & scl_f;
        stop_c   = sda_rise & scl_f;
        rx_byte  = {rxsh[6:0], sda_f};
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

    // Main I2C slave protocol engine
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
            bitcnt  <= 4'd0;
            rxsh    <= 8'd0;
            txsh    <= 8'd0;
            addr_ph <= 1'b0;
            ptr_ph  <= 1'b0;
            rd      <= 1'b0;
            mack    <= 1'b0;
        end else if (start_c) begin
            state   <= S_RXB;
            bitcnt  <= 4'd0;
            addr_ph <= 1'b1;
            ptr_ph  <= 1'b0;
            rd      <= 1'b0;
            sda_o   <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything except START
                end

                S_RXB: begin
                    if (scl_rise) begin
                        rxsh   <= rx_byte;
                        bitcnt <= bitcnt + 4'd1;
                        if (bitcnt == 4'd7) begin
                            state <= S_ACKD;
                            if (addr_ph) begin
                                if (rx_byte[7:1] == 7'h3C) begin
                                    addr_ph <= 1'b0;
                                    rd      <= rx_byte[0];
                                    ptr_ph  <= ~rx_byte[0];
                                end else begin
                                    state <= S_IDLE;  // not acknowledged, ignore until START
                                end
                            end else begin
                                if (ptr_ph) begin
                                    ptr    <= rx_byte;
                                    ptr_ph <= 1'b0;
                                end else begin
                                    if (ptr[7:2] == 6'd0) begin
                                        case (ptr[1:0])
                                            2'd0: reg0_o <= rx_byte;
                                            2'd1: reg1_o <= rx_byte;
                                            2'd2: reg2_o <= rx_byte;
                                            2'd3: reg3_o <= rx_byte;
                                            default: ;
                                        endcase
                                    end
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end
                end

                S_ACKD: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;   // acknowledge
                        state <= S_ACKW;
                    end
                end

                S_ACKW: begin
                    if (scl_fall) begin
                        if (rd) begin
                            sda_o  <= rd_val[7];
                            txsh   <= rd_val;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd0;
                            state  <= S_TXB;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= S_RXB;
                        end
                    end
                end

                S_TXB: begin
                    if (scl_rise) begin
                        txsh   <= txsh << 1;
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;   // release after last bit
                            state <= S_MACK;
                        end else begin
                            sda_o <= txsh[7];
                        end
                    end
                end

                S_MACK: begin
                    if (scl_rise) begin
                        mack <= ~sda_f;      // master ACK = low
                    end else if (scl_fall) begin
                        if (mack) begin
                            sda_o  <= rd_val[7];
                            txsh   <= rd_val;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd0;
                            state  <= S_TXB;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
