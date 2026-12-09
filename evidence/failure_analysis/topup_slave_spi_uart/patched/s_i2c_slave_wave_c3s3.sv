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

    // ------------------------------------------------------------
    // Input synchronisation and glitch filtering (pulses <= 4 clk ignored)
    // ------------------------------------------------------------
    logic scl_s;
    logic sda_s;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .in(scl),   .out(scl_s));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .in(sda_i), .out(sda_s));

    logic s_prev, d_prev;

    logic rise_ev, fall_ev, start_ev, stop_ev;

    always_comb begin
        rise_ev  = scl_s & ~s_prev;
        fall_ev  = ~scl_s & s_prev;
        start_ev = scl_s & s_prev & d_prev & ~sda_s;
        stop_ev  = scl_s & s_prev & ~d_prev & sda_s;
    end

    // ------------------------------------------------------------
    // Protocol state
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE,
        ST_ADDR,
        ST_WPTR,
        ST_WDATA,
        ST_TX
    } state_t;

    state_t     state;
    logic [3:0] bitcnt;
    logic [7:0] shift;
    logic [7:0] txbyte;
    logic [7:0] ptr;
    logic       first;
    logic       mack;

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

    always_ff @(posedge clk) begin
        if (rst) begin
            s_prev <= 1'b1;
            d_prev <= 1'b1;
            state  <= ST_IDLE;
            bitcnt <= 4'd0;
            shift  <= 8'h00;
            txbyte <= 8'h00;
            ptr    <= 8'h00;
            first  <= 1'b0;
            mack   <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            s_prev <= scl_s;
            d_prev <= sda_s;

            if (start_ev) begin
                state  <= ST_ADDR;
                bitcnt <= 4'd0;
                first  <= 1'b0;
                sda_o  <= 1'b1;
            end else if (stop_ev) begin
                state  <= ST_IDLE;
                bitcnt <= 4'd0;
                first  <= 1'b0;
                sda_o  <= 1'b1;
            end else if (rise_ev) begin
                if (state != ST_IDLE) begin
                    if (bitcnt < 4'd8 && state != ST_TX)
                        shift <= {shift[6:0], sda_s};
                    if (bitcnt == 4'd8)
                        mack <= ~sda_s;
                    if (bitcnt < 4'd9)
                        bitcnt <= bitcnt + 4'd1;
                end
            end else if (fall_ev) begin
                if (state != ST_IDLE) begin
                    if (bitcnt == 4'd8) begin
                        case (state)
                            ST_ADDR: begin
                                if (shift[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    first <= 1'b1;
                                    state <= shift[0] ? ST_TX : ST_WPTR;
                                end else begin
                                    state <= ST_IDLE;
                                    sda_o <= 1'b1;
                                end
                            end
                            ST_WPTR: begin
                                ptr   <= shift;
                                sda_o <= 1'b0;
                                state <= ST_WDATA;
                            end
                            ST_WDATA: begin
                                case (ptr)
                                    8'd0:    reg0_o <= shift;
                                    8'd1:    reg1_o <= shift;
                                    8'd2:    reg2_o <= shift;
                                    8'd3:    reg3_o <= shift;
                                    default: ;
                                endcase
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b0;
                            end
                            ST_TX: begin
                                sda_o <= 1'b1;
                                ptr   <= ptr + 8'd1;
                            end
                            default: ;
                        endcase
                    end else if (bitcnt == 4'd9) begin
                        if (state == ST_WDATA || state == ST_WPTR) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                        end else if (state == ST_TX) begin
                            if (first || mack) begin
                                txbyte <= rdata;
                                sda_o  <= rdata[7];
                                bitcnt <= 4'd0;
                                first  <= 1'b0;
                            end else begin
                                state <= ST_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                    end else if (state == ST_TX && bitcnt >= 4'd1 && bitcnt <= 4'd7) begin
                        sda_o <= txbyte[3'd7 - bitcnt[2:0]];
                    end
                end
            end
        end
    end

endmodule

module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic in,
    output logic out
);
    logic       s1, s2;
    logic [3:0] hist;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            hist <= 4'b1111;
            out  <= 1'b1;
        end else begin
            s1   <= in;
            s2   <= s1;
            hist <= {hist[2:0], s2};
            if ({hist, s2} == 5'b11111)
                out <= 1'b1;
            else if ({hist, s2} == 5'b00000)
                out <= 1'b0;
        end
    end
endmodule
