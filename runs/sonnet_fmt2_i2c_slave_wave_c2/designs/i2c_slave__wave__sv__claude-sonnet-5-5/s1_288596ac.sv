module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        s1 <= d;
        s2 <= s1;
        if (rst) begin
            q   <= d;
            cnt <= 3'd0;
        end else if (s2 != q) begin
            if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end else begin
            cnt <= 3'd0;
        end
    end
endmodule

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
        P_IDLE, P_RX, P_ACKW, P_ACK, P_TX, P_MACKW, P_MACK
    } phase_t;

    phase_t     phase;
    logic       scl_f, sda_f, scl_p, sda_p;
    logic [2:0] cnt;
    logic [7:0] sh, txs, ptr;
    logic       is_addr, ptr_next, rw;
    logic [7:0] rdval;
    logic [7:0] rxbyte;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic start_c, stop_c, scl_rise, scl_fall;
    always_comb begin
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        rxbyte   = {sh[6:0], sda_f};
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p    <= scl;
            sda_p    <= sda_i;
            sda_o    <= 1'b1;
            phase    <= P_IDLE;
            cnt      <= 3'd0;
            sh       <= 8'h00;
            txs      <= 8'h00;
            ptr      <= 8'h00;
            is_addr  <= 1'b0;
            ptr_next <= 1'b0;
            rw       <= 1'b0;
            reg0_o   <= 8'h00;
            reg1_o   <= 8'h00;
            reg2_o   <= 8'h00;
            reg3_o   <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (start_c) begin
                phase   <= P_RX;
                cnt     <= 3'd0;
                is_addr <= 1'b1;
                sda_o   <= 1'b1;
            end else if (stop_c) begin
                phase <= P_IDLE;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (phase)
                    P_RX: begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 3'd1;
                        if (cnt == 3'd7) begin
                            if (is_addr) begin
                                if (rxbyte[7:1] == 7'h3C) begin
                                    rw       <= rxbyte[0];
                                    ptr_next <= ~rxbyte[0];
                                    is_addr  <= 1'b0;
                                    phase    <= P_ACKW;
                                end else begin
                                    phase <= P_IDLE;
                                end
                            end else begin
                                if (ptr_next) begin
                                    ptr      <= rxbyte;
                                    ptr_next <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= rxbyte;
                                        8'd1: reg1_o <= rxbyte;
                                        8'd2: reg2_o <= rxbyte;
                                        8'd3: reg3_o <= rxbyte;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                phase <= P_ACKW;
                            end
                        end
                    end
                    P_TX: begin
                        if (cnt == 3'd7) begin
                            ptr   <= ptr + 8'd1;
                            phase <= P_MACKW;
                        end else begin
                            txs <= {txs[6:0], 1'b0};
                            cnt <= cnt + 3'd1;
                        end
                    end
                    P_MACK: begin
                        if (sda_f) phase <= P_IDLE;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (phase)
                    P_ACKW: begin
                        sda_o <= 1'b0;
                        phase <= P_ACK;
                    end
                    P_ACK: begin
                        cnt <= 3'd0;
                        if (rw) begin
                            txs   <= rdval;
                            sda_o <= rdval[7];
                            phase <= P_TX;
                        end else begin
                            sda_o <= 1'b1;
                            phase <= P_RX;
                        end
                    end
                    P_TX: begin
                        sda_o <= txs[7];
                    end
                    P_MACKW: begin
                        sda_o <= 1'b1;
                        phase <= P_MACK;
                    end
                    P_MACK: begin
                        txs   <= rdval;
                        sda_o <= rdval[7];
                        cnt   <= 3'd0;
                        phase <= P_TX;
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
