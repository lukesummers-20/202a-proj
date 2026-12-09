module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [3:0] hist;
    logic [4:0] nxt;

    always_comb nxt = {hist, s2};

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            hist <= 4'hF;
            q    <= 1'b1;
        end else begin
            s1   <= d;
            s2   <= s1;
            hist <= nxt[3:0];
            if (nxt == 5'h1F)
                q <= 1'b1;
            else if (nxt == 5'h00)
                q <= 1'b0;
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

    typedef enum logic [3:0] {
        S_IGN,
        S_ADDR,
        S_ADDR_DONE,
        S_ADDR_ACK,
        S_PTR,
        S_WDATA,
        S_W_DONE,
        S_WACK,
        S_RDATA,
        S_RACK,
        S_RACK_OK
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic scl_rise, scl_fall, start_c, stop_c;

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

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & sda_p & ~sda_f;
        stop_c   = scl_f & scl_p & ~sda_p & sda_f;
    end

    logic [7:0] ptr;
    logic [7:0] rx;
    logic [7:0] tx;
    logic [2:0] bitcnt;
    logic       dir;
    logic [7:0] rbyte;
    logic [7:0] rx_next;

    always_comb begin
        case (ptr)
            8'd0:    rbyte = reg0_o;
            8'd1:    rbyte = reg1_o;
            8'd2:    rbyte = reg2_o;
            8'd3:    rbyte = reg3_o;
            8'd4:    rbyte = reg4_i;
            8'd5:    rbyte = reg5_i;
            8'd6:    rbyte = reg6_i;
            8'd7:    rbyte = reg7_i;
            default: rbyte = 8'h00;
        endcase
        rx_next = {rx[6:0], sda_f};
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IGN;
            sda_o  <= 1'b1;
            bitcnt <= 3'd0;
            rx     <= 8'h00;
            tx     <= 8'h00;
            dir    <= 1'b0;
            ptr    <= 8'h00;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else if (start_c) begin
            state  <= S_ADDR;
            sda_o  <= 1'b1;
            bitcnt <= 3'd0;
        end else if (stop_c) begin
            state  <= S_IGN;
            sda_o  <= 1'b1;
        end else begin
            case (state)
                S_IGN: begin
                    sda_o <= 1'b1;
                end

                S_ADDR: begin
                    if (scl_rise) begin
                        rx <= rx_next;
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            state  <= S_ADDR_DONE;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_ADDR_DONE: begin
                    if (scl_fall) begin
                        if (rx[7:1] == 7'h3C) begin   // 0x3C
                            sda_o <= 1'b0;
                            dir   <= rx[0];
                            state <= S_ADDR_ACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IGN;
                        end
                    end
                end

                S_ADDR_ACK: begin
                    if (scl_fall) begin
                        bitcnt <= 3'd0;
                        if (dir) begin
                            tx    <= rbyte;
                            sda_o <= rbyte[7];
                            state <= S_RDATA;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_PTR;
                        end
                    end
                end

                S_PTR, S_WDATA: begin
                    if (scl_rise) begin
                        rx <= rx_next;
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            state  <= S_W_DONE;
                            if (state == S_PTR) begin
                                ptr <= rx_next;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= rx_next;
                                    8'd1: reg1_o <= rx_next;
                                    8'd2: reg2_o <= rx_next;
                                    8'd3: reg3_o <= rx_next;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_W_DONE: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_WACK;
                    end
                end

                S_WACK: begin
                    if (scl_fall) begin
                        sda_o  <= 1'b1;
                        bitcnt <= 3'd0;
                        state  <= S_WDATA;
                    end
                end

                S_RDATA: begin
                    if (scl_rise && bitcnt == 3'd7) begin
                        ptr <= ptr + 8'd1;
                    end
                    if (scl_fall) begin
                        if (bitcnt == 3'd7) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 3'd0;
                            state  <= S_RACK;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                            sda_o  <= tx[3'd6 - bitcnt];
                        end
                    end
                end

                S_RACK: begin
                    if (scl_rise) begin
                        if (sda_f)
                            state <= S_IGN;
                        else
                            state <= S_RACK_OK;
                    end
                end

                S_RACK_OK: begin
                    if (scl_fall) begin
                        tx     <= rbyte;
                        sda_o  <= rbyte[7];
                        bitcnt <= 3'd0;
                        state  <= S_RDATA;
                    end
                end

                default: begin
                    state <= S_IGN;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
