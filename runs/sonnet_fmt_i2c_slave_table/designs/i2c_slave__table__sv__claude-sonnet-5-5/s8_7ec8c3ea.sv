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
        S_IDLE,
        S_RX,
        S_RXDONE,
        S_ACK,
        S_TX,
        S_MACK,
        S_MACKR
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic fscl, fsda, fscl_p, fsda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= scl;
            scl_s2  <= scl;
            sda_s1  <= sda_i;
            sda_s2  <= sda_i;
            fscl    <= scl;
            fsda    <= sda_i;
            fscl_p  <= scl;
            fsda_p  <= sda_i;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            fscl_p <= fscl;
            fsda_p <= fsda;

            if (scl_s2 == fscl) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd5) begin
                fscl    <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == fsda) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd5) begin
                fsda    <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = fscl & ~fscl_p;
        scl_fall = ~fscl & fscl_p;
        start_c  = fscl & fscl_p & ~fsda & fsda_p;
        stop_c   = fscl & fscl_p & fsda & ~fsda_p;
    end

    // registers
    logic [7:0] regs0, regs1, regs2, regs3;
    logic [7:0] ptr;
    logic [7:0] shreg, txsh;
    logic [2:0] bitcnt;
    logic       is_addr, rw, have_ptr, m_ack;

    assign reg0_o = regs0;
    assign reg1_o = regs1;
    assign reg2_o = regs2;
    assign reg3_o = regs3;

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0:    rdval = regs0;
            8'd1:    rdval = regs1;
            8'd2:    rdval = regs2;
            8'd3:    rdval = regs3;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    logic [7:0] rxbyte;
    assign rxbyte = {shreg[6:0], fsda};

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            bitcnt   <= 3'd0;
            shreg    <= 8'h00;
            txsh     <= 8'h00;
            is_addr  <= 1'b1;
            rw       <= 1'b0;
            have_ptr <= 1'b0;
            m_ack    <= 1'b0;
            ptr      <= 8'h00;
            regs0    <= 8'h00;
            regs1    <= 8'h00;
            regs2    <= 8'h00;
            regs3    <= 8'h00;
        end else begin
            if (start_c) begin
                state   <= S_RX;
                bitcnt  <= 3'd0;
                is_addr <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
            end else if (scl_rise) begin
                case (state)
                    S_RX: begin
                        shreg <= rxbyte;
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            if (is_addr) begin
                                if (rxbyte[7:1] == 7'h3C) begin
                                    state    <= S_RXDONE;
                                    rw       <= rxbyte[0];
                                    is_addr  <= 1'b0;
                                    have_ptr <= 1'b0;
                                end else begin
                                    state <= S_IDLE;
                                end
                            end else begin
                                state <= S_RXDONE;
                                if (!have_ptr) begin
                                    ptr      <= rxbyte;
                                    have_ptr <= 1'b1;
                                end else begin
                                    case (ptr)
                                        8'd0: regs0 <= rxbyte;
                                        8'd1: regs1 <= rxbyte;
                                        8'd2: regs2 <= rxbyte;
                                        8'd3: regs3 <= rxbyte;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                    S_MACK: begin
                        m_ack <= ~fsda;
                        state <= S_MACKR;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_IDLE: sda_o <= 1'b1;
                    S_RX:   sda_o <= 1'b1;
                    S_RXDONE: begin
                        sda_o <= 1'b0;
                        state <= S_ACK;
                    end
                    S_ACK: begin
                        if (rw) begin
                            sda_o  <= rdval[7];
                            txsh   <= {rdval[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            state  <= S_TX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 3'd0;
                            state  <= S_RX;
                        end
                    end
                    S_TX: begin
                        if (bitcnt == 3'd7) begin
                            sda_o <= 1'b1;
                            state <= S_MACK;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                            sda_o  <= txsh[7];
                            txsh   <= {txsh[6:0], 1'b0};
                        end
                    end
                    S_MACKR: begin
                        if (m_ack) begin
                            sda_o  <= rdval[7];
                            txsh   <= {rdval[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            state  <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
