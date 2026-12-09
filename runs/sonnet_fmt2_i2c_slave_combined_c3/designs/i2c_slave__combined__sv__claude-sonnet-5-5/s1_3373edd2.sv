module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic s1, s2;
    logic [3:0] hist;
    always_ff @(posedge clk) begin
        s1 <= din;
        s2 <= s1;
        if (rst) begin
            hist <= 4'b1111;
            dout <= 1'b1;
        end else begin
            hist <= {hist[2:0], s2};
            if (&{hist, s2})
                dout <= 1'b1;
            else if (~|{hist, s2})
                dout <= 1'b0;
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
        ST_IDLE  = 3'd0,
        ST_ADDR  = 3'd1,
        ST_PTR   = 3'd2,
        ST_WDATA = 3'd3,
        ST_RACK  = 3'd4,
        ST_RDATA = 3'd5
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & ~sda_f & sda_p;
        stop_c   = scl_f & scl_p & sda_f & ~sda_p;
    end

    logic [3:0] cnt;
    logic [7:0] shreg;
    logic [7:0] ptr;
    logic [7:0] tx;
    logic       mack;

    logic [7:0] regval;
    always_comb begin
        case (ptr)
            8'd0:    regval = reg0_o;
            8'd1:    regval = reg1_o;
            8'd2:    regval = reg2_o;
            8'd3:    regval = reg3_o;
            8'd4:    regval = reg4_i;
            8'd5:    regval = reg5_i;
            8'd6:    regval = reg6_i;
            8'd7:    regval = reg7_i;
            default: regval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        scl_p <= scl_f;
        sda_p <= sda_f;
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            state  <= ST_IDLE;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            shreg  <= 8'h00;
            ptr    <= 8'h00;
            tx     <= 8'h00;
            mack   <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            if (start_c) begin
                state <= ST_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= ST_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (cnt < 4'd8) begin
                    shreg <= {shreg[6:0], sda_f};
                    cnt   <= cnt + 4'd1;
                end else if (cnt == 4'd8) begin
                    mack <= ~sda_f;
                    cnt  <= 4'd9;
                end
            end else if (scl_fall) begin
                if (cnt >= 4'd1 && cnt <= 4'd7) begin
                    if (state == ST_RDATA)
                        sda_o <= tx[3'd7 - cnt[2:0]];
                end else if (cnt == 4'd8) begin
                    case (state)
                        ST_ADDR: begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                state <= shreg[0] ? ST_RACK : ST_PTR;
                            end else begin
                                sda_o <= 1'b1;
                                state <= ST_IDLE;
                            end
                        end
                        ST_PTR: begin
                            ptr   <= shreg;
                            sda_o <= 1'b0;
                            state <= ST_WDATA;
                        end
                        ST_WDATA: begin
                            sda_o <= 1'b0;
                            ptr   <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= shreg;
                                8'd1: reg1_o <= shreg;
                                8'd2: reg2_o <= shreg;
                                8'd3: reg3_o <= shreg;
                                default: ;
                            endcase
                        end
                        ST_RDATA: begin
                            sda_o <= 1'b1;
                        end
                        default: begin
                            sda_o <= 1'b1;
                        end
                    endcase
                end else if (cnt == 4'd9) begin
                    cnt <= 4'd0;
                    case (state)
                        ST_PTR, ST_WDATA: begin
                            sda_o <= 1'b1;
                        end
                        ST_RACK: begin
                            tx    <= regval;
                            ptr   <= ptr + 8'd1;
                            sda_o <= regval[7];
                            state <= ST_RDATA;
                        end
                        ST_RDATA: begin
                            if (mack) begin
                                tx    <= regval;
                                ptr   <= ptr + 8'd1;
                                sda_o <= regval[7];
                            end else begin
                                sda_o <= 1'b1;
                                state <= ST_IDLE;
                            end
                        end
                        default: begin
                            sda_o <= 1'b1;
                        end
                    endcase
                end
            end
        end
    end

endmodule
