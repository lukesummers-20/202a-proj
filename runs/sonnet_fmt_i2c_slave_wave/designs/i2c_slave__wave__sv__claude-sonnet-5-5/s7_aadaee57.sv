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
    // Synchroniser + glitch filter (pulses of <= 4 clk cycles ignored)
    // ------------------------------------------------------------
    logic scl_f, sda_f;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_p, sda_p;
    logic scl_rise, scl_fall, start_c, stop_c;

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
    end

    // ------------------------------------------------------------
    // Protocol state
    // ------------------------------------------------------------
    typedef enum logic [2:0] {IDLE, ADDR, WPTR, WDATA, RDATA} state_t;
    state_t state;

    logic [3:0] bitcnt;
    logic [7:0] shift;
    logic [7:0] ptr;
    logic [7:0] txb;
    logic       ack_req;
    logic       nack;

    logic [7:0] rd_val;
    logic [7:0] rx_byte;

    always_comb begin
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
        rx_byte = {shift[6:0], sda_f};
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            state   <= IDLE;
            bitcnt  <= 4'd0;
            shift   <= 8'h00;
            ptr     <= 8'h00;
            txb     <= 8'h00;
            ack_req <= 1'b0;
            nack    <= 1'b0;
            sda_o   <= 1'b1;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state   <= ADDR;
                bitcnt  <= 4'd0;
                ack_req <= 1'b0;
                nack    <= 1'b0;
                sda_o   <= 1'b1;
            end else if (stop_c) begin
                state   <= IDLE;
                ack_req <= 1'b0;
                sda_o   <= 1'b1;
            end else if (scl_rise && state != IDLE) begin
                if (bitcnt != 4'd9)
                    bitcnt <= bitcnt + 4'd1;
                if (bitcnt < 4'd8)
                    shift <= rx_byte;

                if (bitcnt == 4'd7) begin
                    case (state)
                        ADDR: begin
                            if (rx_byte[7:1] == 7'h3C) begin
                                ack_req <= 1'b1;
                                nack    <= 1'b0;
                                state   <= rx_byte[0] ? RDATA : WPTR;
                            end else begin
                                state <= IDLE;
                            end
                        end
                        WPTR: begin
                            ptr     <= rx_byte;
                            ack_req <= 1'b1;
                            state   <= WDATA;
                        end
                        WDATA: begin
                            case (ptr)
                                8'd0: reg0_o <= rx_byte;
                                8'd1: reg1_o <= rx_byte;
                                8'd2: reg2_o <= rx_byte;
                                8'd3: reg3_o <= rx_byte;
                                default: ;
                            endcase
                            ptr     <= ptr + 8'd1;
                            ack_req <= 1'b1;
                        end
                        default: ;
                    endcase
                end

                if (bitcnt == 4'd8 && state == RDATA && !ack_req)
                    nack <= sda_f;
            end else if (scl_fall && state != IDLE) begin
                if (bitcnt == 4'd8) begin
                    sda_o <= ~ack_req;
                end else if (bitcnt == 4'd9) begin
                    bitcnt  <= 4'd0;
                    ack_req <= 1'b0;
                    if (state == RDATA) begin
                        if (nack) begin
                            state <= IDLE;
                            sda_o <= 1'b1;
                        end else begin
                            txb   <= rd_val;
                            sda_o <= rd_val[7];
                            ptr   <= ptr + 8'd1;
                        end
                    end else begin
                        sda_o <= 1'b1;
                    end
                end else if (state == RDATA && bitcnt != 4'd0) begin
                    sda_o <= txb[~bitcnt[2:0]];
                end
            end
        end
    end

endmodule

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
