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
        S_IDLE, S_RX, S_ACKPRE, S_ACKHOLD, S_TX, S_MACK, S_MACKHOLD
    } state_t;

    typedef enum logic [1:0] {K_ADDR, K_PTR, K_DATA} kind_t;

    state_t state;
    kind_t  kind;

    logic scl_f, sda_f, scl_d, sda_d;
    logic scl_rise, scl_fall, start_c, stop_c;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_d <= 1'b1;
            sda_d <= 1'b1;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;
        end
    end

    assign scl_rise = scl_f & ~scl_d;
    assign scl_fall = ~scl_f & scl_d;
    assign start_c  = ~sda_f & sda_d & scl_f;
    assign stop_c   = sda_f & ~sda_d & scl_f;

    logic [7:0] regs [4];
    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] txsh;
    logic [3:0] cnt;
    logic       rw;
    logic [7:0] rd;
    logic [7:0] rx_byte;

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    always_comb begin
        case (ptr)
            8'd0: rd = regs[0];
            8'd1: rd = regs[1];
            8'd2: rd = regs[2];
            8'd3: rd = regs[3];
            8'd4: rd = reg4_i;
            8'd5: rd = reg5_i;
            8'd6: rd = reg6_i;
            8'd7: rd = reg7_i;
            default: rd = 8'h00;
        endcase
    end

    assign rx_byte = {sh[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            kind  <= K_ADDR;
            sda_o <= 1'b1;
            cnt   <= 4'd0;
            sh    <= 8'd0;
            txsh  <= 8'd0;
            rw    <= 1'b0;
            ptr   <= 8'd0;
            regs[0] <= 8'd0;
            regs[1] <= 8'd0;
            regs[2] <= 8'd0;
            regs[3] <= 8'd0;
        end else begin
            if (start_c) begin
                state <= S_RX;
                kind  <= K_ADDR;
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
                    S_RX: begin
                        if (scl_rise) begin
                            sh <= rx_byte;
                            if (cnt == 4'd7) begin
                                cnt <= 4'd0;
                                case (kind)
                                    K_ADDR: begin
                                        if (rx_byte[7:1] == 7'h3C) begin
                                            rw    <= rx_byte[0];
                                            state <= S_ACKPRE;
                                        end else begin
                                            state <= S_IDLE;
                                        end
                                    end
                                    K_PTR: begin
                                        ptr   <= rx_byte;
                                        state <= S_ACKPRE;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: regs[0] <= rx_byte;
                                            8'd1: regs[1] <= rx_byte;
                                            8'd2: regs[2] <= rx_byte;
                                            8'd3: regs[3] <= rx_byte;
                                            default: ;
                                        endcase
                                        ptr   <= ptr + 8'd1;
                                        state <= S_ACKPRE;
                                    end
                                endcase
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end
                    S_ACKPRE: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACKHOLD;
                        end
                    end
                    S_ACKHOLD: begin
                        if (scl_fall) begin
                            cnt <= 4'd0;
                            if (rw) begin
                                sda_o <= rd[7];
                                txsh  <= {rd[6:0], 1'b0};
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                                kind  <= (kind == K_ADDR) ? K_PTR : K_DATA;
                            end
                        end
                    end
                    S_TX: begin
                        if (scl_rise) begin
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_MACK;
                            end else begin
                                sda_o <= txsh[7];
                                txsh  <= {txsh[6:0], 1'b0};
                            end
                        end
                    end
                    S_MACK: begin
                        sda_o <= 1'b1;
                        if (scl_rise) begin
                            if (!sda_f) state <= S_MACKHOLD;
                            else        state <= S_IDLE;
                        end
                    end
                    S_MACKHOLD: begin
                        if (scl_fall) begin
                            cnt   <= 4'd0;
                            sda_o <= rd[7];
                            txsh  <= {rd[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            state <= S_TX;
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
