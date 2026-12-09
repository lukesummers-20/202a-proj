module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1, s2;
    logic [3:0] hist;

    always_ff @(posedge clk) begin
        s1 <= din;
        s2 <= s1;
        if (rst) begin
            hist <= {4{s2}};
            dout <= s2;
        end else begin
            hist <= {hist[2:0], s2};
            // output follows the input only after 5 consecutive equal samples
            if ((hist == {4{s2}}) && (dout != s2))
                dout <= s2;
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

    typedef enum logic [2:0] {S_IGN, S_ADDR, S_PTR, S_WR, S_RD} state_t;

    state_t     state;
    logic [3:0] bitcnt;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       first;

    logic scl_f, sda_f, scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic start_c, stop_c, scl_rise, scl_fall;
    assign start_c  = sda_p & ~sda_f & scl_f;
    assign stop_c   = ~sda_p & sda_f & scl_f;
    assign scl_rise = ~scl_p & scl_f;
    assign scl_fall = scl_p & ~scl_f;

    logic [7:0] rd_byte;
    always_comb begin
        case (ptr)
            8'd0:    rd_byte = reg0_o;
            8'd1:    rd_byte = reg1_o;
            8'd2:    rd_byte = reg2_o;
            8'd3:    rd_byte = reg3_o;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IGN;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
            first  <= 1'b0;
            shift  <= 8'h00;
            tx     <= 8'h00;
            ptr    <= 8'h00;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
            scl_p  <= scl_f;
            sda_p  <= sda_f;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state  <= S_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
                first  <= 1'b0;
            end else if (stop_c) begin
                state  <= S_IGN;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (scl_rise) begin
                if (state != S_IGN) begin
                    if (bitcnt < 4'd8) begin
                        shift  <= {shift[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (bitcnt == 4'd8) begin
                        bitcnt <= 4'd9;
                        if (state == S_RD && !first && sda_f)
                            state <= S_IGN;
                    end
                end
            end else if (scl_fall) begin
                case (state)
                    S_ADDR: begin
                        if (bitcnt == 4'd8) begin
                            if (shift[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                state <= shift[0] ? S_RD : S_PTR;
                                first <= shift[0];
                            end else begin
                                state <= S_IGN;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    S_PTR: begin
                        if (bitcnt == 4'd8) begin
                            ptr   <= shift;
                            sda_o <= 1'b0;
                            state <= S_WR;
                        end else if (bitcnt == 4'd9) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                        end
                    end
                    S_WR: begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b0;
                            ptr   <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= shift;
                                8'd1: reg1_o <= shift;
                                8'd2: reg2_o <= shift;
                                8'd3: reg3_o <= shift;
                                default: ;
                            endcase
                        end else if (bitcnt == 4'd9) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                        end
                    end
                    S_RD: begin
                        if (bitcnt == 4'd9) begin
                            sda_o  <= rd_byte[7];
                            tx     <= {rd_byte[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd0;
                            first  <= 1'b0;
                        end else if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (bitcnt != 4'd0) begin
                            sda_o <= tx[7];
                            tx    <= {tx[6:0], 1'b0};
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
