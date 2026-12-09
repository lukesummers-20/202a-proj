module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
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
        S_IDLE,
        S_RX,
        S_ACKSET,
        S_ACKTX,
        S_TX,
        S_RACK,
        S_RNEXT
    } state_t;

    state_t state;

    logic scl_f, sda_f, scl_p, sda_p;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start, stop;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start    = ~sda_f & sda_p & scl_f;
    assign stop     = sda_f & ~sda_p & scl_f;

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] txsh;
    logic [3:0] cnt;
    logic       is_addr, first, rw, ack;

    logic [7:0] rdata;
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

    logic [7:0] rxbyte;
    assign rxbyte = {sh[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            sh      <= 8'd0;
            txsh    <= 8'd0;
            cnt     <= 4'd0;
            is_addr <= 1'b1;
            first   <= 1'b1;
            rw      <= 1'b0;
            ack     <= 1'b0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else begin
            if (start) begin
                state   <= S_RX;
                cnt     <= 4'd0;
                is_addr <= 1'b1;
                first   <= 1'b1;
            end else if (stop) begin
                state <= S_IDLE;
            end else begin
                case (state)
                    S_RX: begin
                        if (scl_rise) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd7) begin
                                state <= S_ACKSET;
                                if (is_addr) begin
                                    is_addr <= 1'b0;
                                    if (rxbyte[7:1] == 7'h3C) begin
                                        ack <= 1'b1;
                                        rw  <= rxbyte[0];
                                    end else begin
                                        ack <= 1'b0;
                                    end
                                end else begin
                                    ack <= 1'b1;
                                    if (first) begin
                                        ptr   <= rxbyte;
                                        first <= 1'b0;
                                    end else begin
                                        ptr <= ptr + 8'd1;
                                        case (ptr)
                                            8'd0: reg0_o <= rxbyte;
                                            8'd1: reg1_o <= rxbyte;
                                            8'd2: reg2_o <= rxbyte;
                                            8'd3: reg3_o <= rxbyte;
                                            default: ;
                                        endcase
                                    end
                                end
                            end
                        end
                    end

                    S_ACKSET: begin
                        if (scl_fall) begin
                            if (ack) begin
                                sda_o <= 1'b0;
                                state <= S_ACKTX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    S_ACKTX: begin
                        if (scl_fall) begin
                            cnt <= 4'd0;
                            if (rw) begin
                                sda_o <= rdata[7];
                                txsh  <= {rdata[6:0], 1'b0};
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd7) ptr <= ptr + 8'd1;
                        end
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_RACK;
                            end else begin
                                sda_o <= txsh[7];
                                txsh  <= {txsh[6:0], 1'b0};
                            end
                        end
                    end

                    S_RACK: begin
                        if (scl_rise) begin
                            if (!sda_f) state <= S_RNEXT;
                            else        state <= S_IDLE;
                        end
                    end

                    S_RNEXT: begin
                        if (scl_fall) begin
                            sda_o <= rdata[7];
                            txsh  <= {rdata[6:0], 1'b0};
                            cnt   <= 4'd0;
                            state <= S_TX;
                        end
                    end

                    default: ;
                endcase
            end
        end
    end

endmodule
