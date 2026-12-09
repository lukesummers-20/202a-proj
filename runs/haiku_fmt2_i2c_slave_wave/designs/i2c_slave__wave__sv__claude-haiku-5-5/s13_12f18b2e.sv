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
        S_IDLE,   // waiting for START
        S_RX,     // receiving 8 bits
        S_ACKD,   // 8 bits received, waiting for falling edge of 9th pulse
        S_ACKW,   // our ACK driven, waiting for rising edge of 9th pulse
        S_ACKF,   // waiting for falling edge after 9th pulse (release / load next byte)
        S_TX,     // transmitting 8 bits
        S_TXA,    // waiting for falling edge to release line for master ACK
        S_TXB     // waiting for rising edge to sample master ACK
    } state_t;

    state_t state;

    // Synchronizer and glitch filter (level must hold 5 consecutive clk samples)
    logic       scl_s1, scl_s2, sda_s1, sda_s2;
    logic [3:0] scl_h, sda_h;
    logic       scl_f, sda_f;
    logic       scl_p, sda_p;

    logic [2:0] cnt;
    logic [7:0] rxb;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic       is_addr;
    logic       rw;
    logic       first;
    logic [7:0] rdata;

    logic start_ev, stop_ev, rise_ev, fall_ev;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1;
            scl_s2 <= 1'b1;
            sda_s1 <= 1'b1;
            sda_s2 <= 1'b1;
            scl_h  <= 4'hF;
            sda_h  <= 4'hF;
            scl_f  <= 1'b1;
            sda_f  <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            scl_h  <= {scl_h[2:0], scl_s2};
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            sda_h  <= {sda_h[2:0], sda_s2};
            if (&{scl_h, scl_s2})
                scl_f <= 1'b1;
            else if (~|{scl_h, scl_s2})
                scl_f <= 1'b0;
            if (&{sda_h, sda_s2})
                sda_f <= 1'b1;
            else if (~|{sda_h, sda_s2})
                sda_f <= 1'b0;
        end
    end

    always_comb begin
        rise_ev  = scl_f & ~scl_p;
        fall_ev  = ~scl_f & scl_p;
        start_ev = scl_f & scl_p & sda_p & ~sda_f;
        stop_ev  = scl_f & scl_p & ~sda_p & sda_f;
    end

    // Register read multiplexer selected by pointer
    always_comb begin
        case (ptr)
            8'd0:    rdata = reg0_o;
            8'd1:    rdata = reg1_o;
            8'd2:    rdata = reg2_o;
            8'd3:    rdata = reg3_o;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
            ptr     <= 8'h00;
            cnt     <= 3'd0;
            rxb     <= 8'h00;
            txsh    <= 8'h00;
            is_addr <= 1'b0;
            rw      <= 1'b0;
            first   <= 1'b0;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_ev) begin
                state   <= S_RX;
                cnt     <= 3'd0;
                is_addr <= 1'b1;
                sda_o   <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: ;

                    S_RX: begin
                        if (rise_ev) begin
                            rxb <= {rxb[6:0], sda_f};
                            if (cnt == 3'd7) begin
                                cnt   <= 3'd0;
                                state <= S_ACKD;
                            end else begin
                                cnt <= cnt + 3'd1;
                            end
                        end
                    end

                    S_ACKD: begin
                        if (fall_ev) begin
                            if (is_addr) begin
                                is_addr <= 1'b0;
                                if (rxb[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    rw    <= rxb[0];
                                    first <= 1'b1;
                                    state <= S_ACKW;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_ACKW;
                                if (first) begin
                                    ptr   <= rxb;
                                    first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0:    reg0_o <= rxb;
                                        8'd1:    reg1_o <= rxb;
                                        8'd2:    reg2_o <= rxb;
                                        8'd3:    reg3_o <= rxb;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end

                    S_ACKW: begin
                        if (rise_ev)
                            state <= S_ACKF;
                    end

                    S_ACKF: begin
                        if (fall_ev) begin
                            cnt <= 3'd0;
                            if (rw) begin
                                sda_o <= rdata[7];
                                txsh  <= {rdata[6:0], 1'b0};
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (rise_ev) begin
                            if (cnt == 3'd7) begin
                                cnt   <= 3'd0;
                                state <= S_TXA;
                            end else begin
                                cnt <= cnt + 3'd1;
                            end
                        end else if (fall_ev) begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                        end
                    end

                    S_TXA: begin
                        if (fall_ev) begin
                            sda_o <= 1'b1;
                            state <= S_TXB;
                        end
                    end

                    S_TXB: begin
                        if (rise_ev) begin
                            if (sda_f)
                                state <= S_IDLE;   // master NACK
                            else
                                state <= S_ACKF;   // master ACK, send next byte
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
