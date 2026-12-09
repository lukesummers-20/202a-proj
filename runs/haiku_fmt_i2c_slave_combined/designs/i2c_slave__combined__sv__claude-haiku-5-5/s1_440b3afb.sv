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
    // Input synchronisation and glitch filter
    // A level change is accepted only after it has persisted for 5 clk
    // cycles, so pulses of 4 clk cycles or fewer are ignored.
    // ------------------------------------------------------------------
    logic scl_s1, scl_s2, scl_f;
    logic sda_s1, sda_s2, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_q, sda_q;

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
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            scl_q <= scl_f;
            sda_q <= sda_f;

            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    // Edge events (in clk domain)
    logic scl_rise, scl_fall, start_ev, stop_ev;
    logic sda_fall, sda_rise;

    assign scl_rise = scl_f & ~scl_q;
    assign scl_fall = ~scl_f & scl_q;
    assign sda_fall = ~sda_f & sda_q;
    assign sda_rise = sda_f & ~sda_q;
    assign start_ev = sda_fall & scl_f;
    assign stop_ev  = sda_rise & scl_f;

    // ------------------------------------------------------------------
    // Protocol state machine
    // ------------------------------------------------------------------
    typedef enum logic [2:0] {
        S_IDLE = 3'd0,  // not in a transfer / ignoring bus
        S_ADDR = 3'd1,  // receiving address byte
        S_RX   = 3'd2,  // receiving a data byte (write transfer)
        S_ACKW = 3'd3,  // byte complete, waiting for fall to drive ACK
        S_ACKH = 3'd4,  // ACK driven, waiting for end of 9th pulse
        S_TX   = 3'd5,  // transmitting a data byte
        S_TXA  = 3'd6,  // 8 bits sent, waiting for fall to release
        S_TXM  = 3'd7   // waiting for master ACK/NACK
    } state_t;

    state_t      state;
    logic [2:0]  cnt;
    logic [7:0]  sh;
    logic [7:0]  rxb;
    logic [7:0]  txsh;
    logic [7:0]  ptr;
    logic        addr_phase;
    logic        is_read;
    logic        first;
    logic        mack;

    logic [7:0]  rdv;

    always_comb begin
        case (ptr)
            8'd0:    rdv = reg0_o;
            8'd1:    rdv = reg1_o;
            8'd2:    rdv = reg2_o;
            8'd3:    rdv = reg3_o;
            8'd4:    rdv = reg4_i;
            8'd5:    rdv = reg5_i;
            8'd6:    rdv = reg6_i;
            8'd7:    rdv = reg7_i;
            default: rdv = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            ptr        <= 8'd0;
            reg0_o     <= 8'd0;
            reg1_o     <= 8'd0;
            reg2_o     <= 8'd0;
            reg3_o     <= 8'd0;
            cnt        <= 3'd0;
            sh         <= 8'd0;
            rxb        <= 8'd0;
            txsh       <= 8'd0;
            addr_phase <= 1'b0;
            is_read    <= 1'b0;
            first      <= 1'b0;
            mack       <= 1'b0;
        end else if (start_ev) begin
            state      <= S_ADDR;
            cnt        <= 3'd0;
            addr_phase <= 1'b1;
            first      <= 1'b0;
            sda_o      <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until the next START
                end

                S_ADDR, S_RX: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (cnt == 3'd7) begin
                            rxb   <= {sh[6:0], sda_f};
                            cnt   <= 3'd0;
                            state <= S_ACKW;
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                S_ACKW: begin
                    if (scl_fall) begin
                        if (addr_phase) begin
                            if (rxb[7:1] == 7'h3C) begin
                                sda_o   <= 1'b0;
                                is_read <= rxb[0];
                                state   <= S_ACKH;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            sda_o <= 1'b0;
                            state <= S_ACKH;
                            if (first) begin
                                ptr   <= rxb;
                                first <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= rxb;
                                    8'd1: reg1_o <= rxb;
                                    8'd2: reg2_o <= rxb;
                                    8'd3: reg3_o <= rxb;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                end

                S_ACKH: begin
                    if (scl_fall) begin
                        addr_phase <= 1'b0;
                        if (addr_phase && is_read) begin
                            sda_o <= rdv[7];
                            txsh  <= {rdv[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd0;
                            state <= S_TX;
                        end else begin
                            if (addr_phase) first <= 1'b1;
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_rise) begin
                        if (cnt == 3'd7) begin
                            cnt   <= 3'd0;
                            state <= S_TXA;
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end else if (scl_fall) begin
                        sda_o <= txsh[7];
                        txsh  <= {txsh[6:0], 1'b0};
                    end
                end

                S_TXA: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= S_TXM;
                    end
                end

                S_TXM: begin
                    if (scl_rise) begin
                        mack <= ~sda_f;
                    end else if (scl_fall) begin
                        if (mack) begin
                            sda_o <= rdv[7];
                            txsh  <= {rdv[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd0;
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
