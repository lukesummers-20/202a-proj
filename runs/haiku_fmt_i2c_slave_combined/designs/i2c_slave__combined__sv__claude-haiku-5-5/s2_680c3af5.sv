module i2c_input_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            cnt <= 3'd0;
            q   <= 1'b1;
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
        ST_IDLE,
        ST_RX,
        ST_RXACK_SET,
        ST_RXACK_HOLD,
        ST_RXACK_REL,
        ST_TX,
        ST_TXACK
    } state_t;

    state_t state;

    logic       scl_f;
    logic       sda_f;
    logic       scl_q;
    logic       sda_q;
    logic       scl_rise;
    logic       scl_fall;
    logic       start_ev;
    logic       stop_ev;

    logic [3:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic       in_addr;
    logic       rw;
    logic       first;
    logic [7:0] byte_in;
    logic [7:0] rdval;

    i2c_input_filter u_filt_scl (.clk(clk), .rst(rst), .d(scl), .q(scl_f));
    i2c_input_filter u_filt_sda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_q <= 1'b1;
            sda_q <= 1'b1;
        end else begin
            scl_q <= scl_f;
            sda_q <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_q;
        scl_fall = ~scl_f & scl_q;
        start_ev = scl_f & sda_q & ~sda_f;
        stop_ev  = scl_f & ~sda_q & sda_f;
        byte_in  = {shreg[6:0], sda_f};
    end

    always_comb begin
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
            state   <= ST_IDLE;
            sda_o   <= 1'b1;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
            ptr     <= 8'h00;
            bitcnt  <= 4'd0;
            shreg   <= 8'h00;
            txsh    <= 8'h00;
            in_addr <= 1'b0;
            rw      <= 1'b0;
            first   <= 1'b0;
        end else if (start_ev) begin
            state   <= ST_RX;
            in_addr <= 1'b1;
            bitcnt  <= 4'd0;
            sda_o   <= 1'b1;
        end else if (stop_ev) begin
            state   <= ST_IDLE;
            sda_o   <= 1'b1;
        end else begin
            case (state)
                ST_IDLE: begin
                    // ignore everything until the next START
                end

                ST_RX: begin
                    if (scl_rise) begin
                        if (bitcnt != 4'd7) begin
                            shreg  <= {shreg[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end else begin
                            bitcnt <= 4'd0;
                            if (in_addr) begin
                                if (byte_in[7:1] == 7'h3C) begin
                                    rw    <= sda_f;
                                    first <= 1'b1;
                                    state <= ST_RXACK_SET;
                                end else begin
                                    state <= ST_IDLE;
                                end
                            end else begin
                                state <= ST_RXACK_SET;
                                if (first) begin
                                    ptr   <= byte_in;
                                    first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= byte_in;
                                        8'd1: reg1_o <= byte_in;
                                        8'd2: reg2_o <= byte_in;
                                        8'd3: reg3_o <= byte_in;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end
                end

                ST_RXACK_SET: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= ST_RXACK_HOLD;
                    end
                end

                ST_RXACK_HOLD: begin
                    if (scl_rise) state <= ST_RXACK_REL;
                end

                ST_RXACK_REL: begin
                    if (scl_fall) begin
                        if (in_addr) begin
                            in_addr <= 1'b0;
                            if (rw) begin
                                sda_o  <= rdval[7];
                                txsh   <= {rdval[6:0], 1'b0};
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 4'd1;
                                state  <= ST_TX;
                            end else begin
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= ST_RX;
                            end
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= ST_RX;
                        end
                    end
                end

                ST_TX: begin
                    if (scl_fall) begin
                        if (bitcnt != 4'd8) begin
                            sda_o  <= txsh[7];
                            txsh   <= {txsh[6:0], 1'b0};
                            bitcnt <= bitcnt + 4'd1;
                        end else begin
                            sda_o <= 1'b1;
                            state <= ST_TXACK;
                        end
                    end
                end

                ST_TXACK: begin
                    if (scl_rise) begin
                        if (sda_f == 1'b0) begin
                            txsh   <= rdval;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd0;
                            state  <= ST_TX;
                        end else begin
                            state <= ST_IDLE;
                        end
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
