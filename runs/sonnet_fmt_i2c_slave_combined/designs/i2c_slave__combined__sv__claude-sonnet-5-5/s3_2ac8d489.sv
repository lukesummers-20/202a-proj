module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1, s2;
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
            if (s2 != q) begin
                if (cnt == 3'd5) begin
                    q   <= s2;
                    cnt <= 3'd0;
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
        ST_IGNORE,
        ST_RX,
        ST_ACKTX,
        ST_ACKHOLD,
        ST_TX,
        ST_ACKIN,
        ST_MACK
    } state_t;

    state_t     state;
    logic       scl_f, sda_f;
    logic       scl_d, sda_d;
    logic [3:0] cnt;
    logic [7:0] sh;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       first, rw, got_ptr;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_d;
    assign scl_fall = ~scl_f & scl_d;
    assign start_c  = scl_f & sda_d & ~sda_f;
    assign stop_c   = scl_f & ~sda_d & sda_f;

    logic [7:0] rbyte;
    logic [7:0] rdata;
    assign rbyte = {sh[6:0], sda_f};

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
            state   <= ST_IGNORE;
            scl_d   <= 1'b1;
            sda_d   <= 1'b1;
            cnt     <= 4'd0;
            sh      <= 8'd0;
            tx      <= 8'd0;
            ptr     <= 8'd0;
            first   <= 1'b0;
            rw      <= 1'b0;
            got_ptr <= 1'b0;
            sda_o   <= 1'b1;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;

            if (start_c) begin
                state <= ST_RX;
                cnt   <= 4'd0;
                first <= 1'b1;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= ST_IGNORE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    ST_IGNORE: begin
                        sda_o <= 1'b1;
                    end
                    ST_RX: begin
                        if (scl_rise) begin
                            sh <= rbyte;
                            if (cnt == 4'd7) begin
                                cnt <= 4'd0;
                                if (first) begin
                                    if (rbyte[7:1] == 7'h3C) begin
                                        first   <= 1'b0;
                                        rw      <= rbyte[0];
                                        got_ptr <= 1'b0;
                                        state   <= ST_ACKTX;
                                    end else begin
                                        state <= ST_IGNORE;
                                    end
                                end else begin
                                    if (!got_ptr) begin
                                        ptr     <= rbyte;
                                        got_ptr <= 1'b1;
                                    end else begin
                                        case (ptr)
                                            8'd0: reg0_o <= rbyte;
                                            8'd1: reg1_o <= rbyte;
                                            8'd2: reg2_o <= rbyte;
                                            8'd3: reg3_o <= rbyte;
                                            default: ;
                                        endcase
                                        ptr <= ptr + 8'd1;
                                    end
                                    state <= ST_ACKTX;
                                end
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end
                    ST_ACKTX: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= ST_ACKHOLD;
                        end
                    end
                    ST_ACKHOLD: begin
                        if (scl_fall) begin
                            if (rw) begin
                                sda_o <= rdata[7];
                                tx    <= {rdata[6:0], 1'b0};
                                ptr   <= ptr + 8'd1;
                                cnt   <= 4'd0;
                                state <= ST_TX;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= ST_RX;
                            end
                        end
                    end
                    ST_TX: begin
                        if (scl_fall) begin
                            if (cnt == 4'd7) begin
                                sda_o <= 1'b1;
                                state <= ST_ACKIN;
                            end else begin
                                sda_o <= tx[7];
                                tx    <= {tx[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end
                    ST_ACKIN: begin
                        if (scl_rise) begin
                            if (sda_f) state <= ST_IGNORE;
                            else       state <= ST_MACK;
                        end
                    end
                    ST_MACK: begin
                        if (scl_fall) begin
                            sda_o <= rdata[7];
                            tx    <= {rdata[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
                            state <= ST_TX;
                        end
                    end
                    default: begin
                        state <= ST_IGNORE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
