module i2c_glitch_filter (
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
        S_ADDR,
        S_ACK_PRE,
        S_ACK_ON,
        S_WBYTE,
        S_RDATA,
        S_RACK
    } state_t;

    state_t state;

    logic scl_f, sda_f, scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic start_c, stop_c, rise, fall;
    assign start_c = scl_f & scl_p & sda_p & ~sda_f;
    assign stop_c  = scl_f & scl_p & ~sda_p & sda_f;
    assign rise    = scl_f & ~scl_p;
    assign fall    = ~scl_f & scl_p;

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [2:0] cnt;
    logic       rw;
    logic       first;
    logic       mack;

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

    logic [7:0] nb;
    assign nb = {shift[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
            ptr    <= 8'h00;
            shift  <= 8'h00;
            tx     <= 8'h00;
            cnt    <= 3'd0;
            rw     <= 1'b0;
            first  <= 1'b0;
            mack   <= 1'b0;
        end else begin
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 3'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR: begin
                        if (rise) begin
                            shift <= nb;
                            cnt   <= cnt + 3'd1;
                            if (cnt == 3'd7) begin
                                if (nb[7:1] == 7'h3C) begin
                                    rw    <= nb[0];
                                    first <= 1'b1;
                                    state <= S_ACK_PRE;
                                end else begin
                                    state <= S_IDLE;
                                end
                            end
                        end
                    end

                    S_WBYTE: begin
                        if (rise) begin
                            shift <= nb;
                            cnt   <= cnt + 3'd1;
                            if (cnt == 3'd7) begin
                                if (first) begin
                                    ptr   <= nb;
                                    first <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0: reg0_o <= nb;
                                        8'd1: reg1_o <= nb;
                                        8'd2: reg2_o <= nb;
                                        8'd3: reg3_o <= nb;
                                        default: ;
                                    endcase
                                end
                                state <= S_ACK_PRE;
                            end
                        end
                    end

                    S_ACK_PRE: begin
                        if (fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK_ON;
                        end
                    end

                    S_ACK_ON: begin
                        if (fall) begin
                            cnt <= 3'd0;
                            if (rw) begin
                                tx    <= rd_data;
                                sda_o <= rd_data[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_RDATA;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_WBYTE;
                            end
                        end
                    end

                    S_RDATA: begin
                        if (fall) begin
                            if (cnt == 3'd7) begin
                                sda_o <= 1'b1;
                                state <= S_RACK;
                                mack  <= 1'b0;
                            end else begin
                                sda_o <= tx[6];
                                tx    <= {tx[6:0], 1'b0};
                                cnt   <= cnt + 3'd1;
                            end
                        end
                    end

                    S_RACK: begin
                        if (rise) begin
                            mack <= ~sda_f;
                        end
                        if (fall) begin
                            if (mack) begin
                                cnt   <= 3'd0;
                                tx    <= rd_data;
                                sda_o <= rd_data[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_RDATA;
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
    end

endmodule
