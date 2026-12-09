module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            dout <= 1'b1;
            cnt  <= 3'd0;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 != dout) begin
                if (cnt == 3'd4) begin
                    dout <= s2;
                    cnt  <= 3'd0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= 3'd0;
            end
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
        S_IGNORE  = 3'd0,
        S_RX      = 3'd1,
        S_ACKWAIT = 3'd2,
        S_ACK     = 3'd3,
        S_TX      = 3'd4,
        S_MACK    = 3'd5
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_prev, sda_prev;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        start_c  = scl_f & scl_prev & sda_prev & ~sda_f;
        stop_c   = scl_f & scl_prev & ~sda_prev & sda_f;
    end

    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] txb;
    logic [3:0] cnt;
    logic       addr_phase;
    logic       got_ptr;
    logic       is_read;
    logic       master_ack;

    logic [7:0] rxbyte;
    logic [7:0] rdval;

    always_comb begin
        rxbyte = {shreg[6:0], sda_f};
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
        scl_prev <= scl_f;
        sda_prev <= sda_f;
        if (rst) begin
            scl_prev   <= 1'b1;
            sda_prev   <= 1'b1;
            state      <= S_IGNORE;
            sda_o      <= 1'b1;
            reg0_o     <= 8'h00;
            reg1_o     <= 8'h00;
            reg2_o     <= 8'h00;
            reg3_o     <= 8'h00;
            ptr        <= 8'h00;
            shreg      <= 8'h00;
            txb        <= 8'h00;
            cnt        <= 4'd0;
            addr_phase <= 1'b1;
            got_ptr    <= 1'b0;
            is_read    <= 1'b0;
            master_ack <= 1'b0;
        end else begin
            if (start_c) begin
                state      <= S_RX;
                cnt        <= 4'd0;
                addr_phase <= 1'b1;
                got_ptr    <= 1'b0;
                is_read    <= 1'b0;
                sda_o      <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGNORE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IGNORE: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (scl_rise) begin
                            shreg <= rxbyte;
                            cnt   <= cnt + 4'd1;
                            if (cnt == 4'd7) begin
                                cnt <= 4'd0;
                                if (addr_phase) begin
                                    if (rxbyte[7:1] == 7'h3C) begin
                                        is_read    <= rxbyte[0];
                                        addr_phase <= 1'b0;
                                        state      <= S_ACKWAIT;
                                    end else begin
                                        state <= S_IGNORE;
                                    end
                                end else if (!got_ptr) begin
                                    ptr     <= rxbyte;
                                    got_ptr <= 1'b1;
                                    state   <= S_ACKWAIT;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= rxbyte;
                                        8'd1: reg1_o <= rxbyte;
                                        8'd2: reg2_o <= rxbyte;
                                        8'd3: reg3_o <= rxbyte;
                                        default: ;
                                    endcase
                                    ptr   <= ptr + 8'd1;
                                    state <= S_ACKWAIT;
                                end
                            end
                        end
                    end

                    S_ACKWAIT: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK;
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            if (is_read) begin
                                txb   <= rdval;
                                sda_o <= rdval[7];
                                cnt   <= 4'd0;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd7) ptr <= ptr + 8'd1;
                        end else if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o      <= 1'b1;
                                master_ack <= 1'b0;
                                state      <= S_MACK;
                            end else begin
                                sda_o <= txb[3'd7 - cnt[2:0]];
                            end
                        end
                    end

                    S_MACK: begin
                        if (scl_rise) begin
                            master_ack <= ~sda_f;
                        end else if (scl_fall) begin
                            if (master_ack) begin
                                txb   <= rdval;
                                sda_o <= rdval[7];
                                cnt   <= 4'd0;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGNORE;
                            end
                        end
                    end

                    default: begin
                        state <= S_IGNORE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
