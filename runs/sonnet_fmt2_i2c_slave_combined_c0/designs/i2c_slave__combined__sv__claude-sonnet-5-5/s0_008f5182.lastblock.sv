module i2c_filter (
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

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_ACKA,
        S_PTR,
        S_WDATA,
        S_ACKW,
        S_RDATA,
        S_RACK
    } state_t;

    state_t     state;
    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic       rw;

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & ~sda_f & sda_p;
    assign stop_c   = scl_f & sda_f & ~sda_p;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0:    rd_data = reg0_o;
            8'd1:    rd_data = reg1_o;
            8'd2:    rd_data = reg2_o;
            8'd3:    rd_data = reg3_o;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        scl_p <= scl_f;
        sda_p <= sda_f;
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            state  <= S_IDLE;
            cnt    <= 4'd0;
            shift  <= 8'd0;
            txsh   <= 8'd0;
            ptr    <= 8'd0;
            rw     <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR, S_PTR, S_WDATA: begin
                        if (scl_rise && cnt < 4'd8) begin
                            shift <= {shift[6:0], sda_f};
                            cnt   <= cnt + 4'd1;
                        end
                        if (scl_fall && cnt == 4'd8) begin
                            if (state == S_ADDR) begin
                                if (shift[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    rw    <= shift[0];
                                    state <= S_ACKA;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end else if (state == S_PTR) begin
                                ptr   <= shift;
                                sda_o <= 1'b0;
                                state <= S_ACKW;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= shift;
                                    8'd1: reg1_o <= shift;
                                    8'd2: reg2_o <= shift;
                                    8'd3: reg3_o <= shift;
                                    default: ;
                                endcase
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b0;
                                state <= S_ACKW;
                            end
                        end
                    end

                    S_ACKA: begin
                        if (scl_fall) begin
                            if (rw) begin
                                txsh  <= rd_data;
                                sda_o <= rd_data[7];
                                ptr   <= ptr + 8'd1;
                                cnt   <= 4'd1;
                                state <= S_RDATA;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_PTR;
                            end
                        end
                    end

                    S_ACKW: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_WDATA;
                        end
                    end

                    S_RDATA: begin
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_RACK;
                            end else begin
                                sda_o <= txsh[6];
                                txsh  <= {txsh[6:0], 1'b1};
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end

                    S_RACK: begin
                        if (scl_fall) begin
                            if (sda_f) begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end else begin
                                txsh  <= rd_data;
                                sda_o <= rd_data[7];
                                ptr   <= ptr + 8'd1;
                                cnt   <= 4'd1;
                                state <= S_RDATA;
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
    end

endmodule
