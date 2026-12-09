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
        S_IDLE   = 3'd0,
        S_RXB    = 3'd1,
        S_RXDONE = 3'd2,
        S_ACKO   = 3'd3,
        S_TXB    = 3'd4,
        S_ACKI   = 3'd5
    } state_t;

    typedef enum logic [1:0] {
        M_ADDR = 2'd0,
        M_PTR  = 2'd1,
        M_DATA = 2'd2
    } mode_t;

    state_t state;
    mode_t  mode;

    logic sc, sd, sc_d, sd_d;
    logic rise, fall, start, stop;
    logic [7:0] sh;
    logic [2:0] bitcnt;
    logic [7:0] ptr;
    logic       rw;
    logic       mack;
    logic [7:0] rd;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(sc));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sd));

    assign rise  = sc & ~sc_d;
    assign fall  = ~sc & sc_d;
    assign start = sc & sd_d & ~sd;
    assign stop  = sc & ~sd_d & sd;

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
            state  <= S_IDLE;
            mode   <= M_ADDR;
            sda_o  <= 1'b1;
            sc_d   <= 1'b1;
            sd_d   <= 1'b1;
            sh     <= 8'h00;
            bitcnt <= 3'd0;
            ptr    <= 8'h00;
            rw     <= 1'b0;
            mack   <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            sc_d <= sc;
            sd_d <= sd;
            if (start) begin
                state  <= S_RXB;
                mode   <= M_ADDR;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
            end else if (stop) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end
                    S_RXB: begin
                        if (rise) begin
                            sh <= {sh[6:0], sd};
                            if (bitcnt == 3'd7) begin
                                state  <= S_RXDONE;
                                bitcnt <= 3'd0;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end
                    S_RXDONE: begin
                        if (fall) begin
                            case (mode)
                                M_ADDR: begin
                                    if (sh[7:1] == 7'h3C) begin
                                        rw    <= sh[0];
                                        mode  <= M_PTR;
                                        sda_o <= 1'b0;
                                        state <= S_ACKO;
                                    end else begin
                                        sda_o <= 1'b1;
                                        state <= S_IDLE;
                                    end
                                end
                                M_PTR: begin
                                    ptr   <= sh;
                                    mode  <= M_DATA;
                                    sda_o <= 1'b0;
                                    state <= S_ACKO;
                                end
                                default: begin
                                    case (ptr)
                                        8'd0: reg0_o <= sh;
                                        8'd1: reg1_o <= sh;
                                        8'd2: reg2_o <= sh;
                                        8'd3: reg3_o <= sh;
                                        default: ;
                                    endcase
                                    ptr   <= ptr + 8'd1;
                                    sda_o <= 1'b0;
                                    state <= S_ACKO;
                                end
                            endcase
                        end
                    end
                    S_ACKO: begin
                        if (fall) begin
                            bitcnt <= 3'd0;
                            if (rw) begin
                                sh    <= rd;
                                sda_o <= rd[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_TXB;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RXB;
                            end
                        end
                    end
                    S_TXB: begin
                        if (fall) begin
                            if (bitcnt == 3'd7) begin
                                sda_o  <= 1'b1;
                                state  <= S_ACKI;
                                bitcnt <= 3'd0;
                            end else begin
                                sda_o  <= sh[6];
                                sh     <= {sh[6:0], 1'b0};
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end
                    S_ACKI: begin
                        if (rise) begin
                            mack <= ~sd;
                        end
                        if (fall) begin
                            if (mack) begin
                                sh     <= rd;
                                sda_o  <= rd[7];
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 3'd0;
                                state  <= S_TXB;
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
