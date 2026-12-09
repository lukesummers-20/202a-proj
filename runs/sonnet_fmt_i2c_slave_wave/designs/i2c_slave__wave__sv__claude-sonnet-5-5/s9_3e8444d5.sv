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
        S_IGN   = 3'd0,
        S_ADDR  = 3'd1,
        S_WPTR  = 3'd2,
        S_WDATA = 3'd3,
        S_RDATA = 3'd4
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic [3:0] bitcnt;
    logic [7:0] shift;
    logic [7:0] txbyte;
    logic [7:0] ptr;
    logic       skipchk;

    logic rise, fall, start_c, stop_c;
    assign rise    = scl_f & ~scl_p;
    assign fall    = ~scl_f & scl_p;
    assign start_c = scl_f & sda_p & ~sda_f;
    assign stop_c  = scl_f & ~sda_p & sda_f;

    logic [7:0] rd;
    always_comb begin
        case (ptr)
            8'd0:    rd = reg0_o;
            8'd1:    rd = reg1_o;
            8'd2:    rd = reg2_o;
            8'd3:    rd = reg3_o;
            8'd4:    rd = reg4_i;
            8'd5:    rd = reg5_i;
            8'd6:    rd = reg6_i;
            8'd7:    rd = reg7_i;
            default: rd = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IGN;
            sda_o   <= 1'b1;
            bitcnt  <= 4'd0;
            shift   <= 8'h00;
            txbyte  <= 8'h00;
            ptr     <= 8'h00;
            skipchk <= 1'b0;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state   <= S_ADDR;
                bitcnt  <= 4'd0;
                sda_o   <= 1'b1;
                skipchk <= 1'b0;
            end else if (stop_c) begin
                state <= S_IGN;
                sda_o <= 1'b1;
            end else if (rise) begin
                if (bitcnt < 4'd8) begin
                    shift  <= {shift[6:0], sda_f};
                    bitcnt <= bitcnt + 4'd1;
                    if (state == S_RDATA && bitcnt == 4'd7)
                        ptr <= ptr + 8'd1;
                end else if (bitcnt == 4'd9) begin
                    bitcnt <= 4'd10;
                    if (state == S_RDATA) begin
                        if (skipchk)
                            skipchk <= 1'b0;
                        else if (sda_f)
                            state <= S_IGN;
                    end
                end
            end else if (fall) begin
                case (state)
                    S_ADDR: begin
                        if (bitcnt == 4'd8) begin
                            if (shift[7:1] == 7'h3C) begin
                                sda_o   <= 1'b0;
                                state   <= shift[0] ? S_RDATA : S_WPTR;
                                skipchk <= shift[0];
                            end else begin
                                state <= S_IGN;
                                sda_o <= 1'b1;
                            end
                            bitcnt <= 4'd9;
                        end
                    end
                    S_WPTR: begin
                        if (bitcnt == 4'd8) begin
                            ptr    <= shift;
                            sda_o  <= 1'b0;
                            state  <= S_WDATA;
                            bitcnt <= 4'd9;
                        end else if (bitcnt == 4'd10) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                        end
                    end
                    S_WDATA: begin
                        if (bitcnt == 4'd8) begin
                            case (ptr)
                                8'd0:    reg0_o <= shift;
                                8'd1:    reg1_o <= shift;
                                8'd2:    reg2_o <= shift;
                                8'd3:    reg3_o <= shift;
                                default: ;
                            endcase
                            ptr    <= ptr + 8'd1;
                            sda_o  <= 1'b0;
                            bitcnt <= 4'd9;
                        end else if (bitcnt == 4'd10) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                        end
                    end
                    S_RDATA: begin
                        if (bitcnt == 4'd8) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd9;
                        end else if (bitcnt == 4'd10) begin
                            txbyte <= rd;
                            sda_o  <= rd[7];
                            bitcnt <= 4'd0;
                        end else if (bitcnt >= 4'd1 && bitcnt <= 4'd7) begin
                            sda_o <= txbyte[3'd7 - bitcnt[2:0]];
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
