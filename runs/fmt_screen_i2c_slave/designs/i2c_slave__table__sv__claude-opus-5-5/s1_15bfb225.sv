module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,     // asynchronous input
    output logic dout     // synchronized, filtered output
);
    logic [1:0] sync;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            sync <= 2'b11;
            dout <= 1'b1;
            cnt  <= '0;
        end else begin
            sync <= {sync[0], din};
            if (sync[1] != dout) begin
                if (cnt == 3'd6) begin
                    dout <= sync[1];
                    cnt  <= '0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= '0;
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
    localparam logic [6:0] DEV_ADDR = 7'h3C;

    typedef enum logic [2:0] {
        S_IDLE,
        S_ADDR,
        S_ADDR_ACK,
        S_WR,
        S_WR_ACK,
        S_RD,
        S_RD_ACK
    } state_t;

    state_t      state;
    logic        scl_f, sda_f, scl_p, sda_p;
    logic        scl_rise, scl_fall, start_c, stop_c;
    logic [3:0]  bit_cnt;
    logic [7:0]  rx_sh;
    logic [7:0]  tx_sh;
    logic [7:0]  ptr;
    logic        rw;
    logic        first_byte;
    logic        mack;
    logic [7:0]  rd_val;
    logic [7:0]  rx_byte;

    i2c_glitch_filter u_f_scl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_f_sda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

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
        rx_byte  = rx_sh;
        unique case (ptr)
            8'd0: rd_val = reg0_o;
            8'd1: rd_val = reg1_o;
            8'd2: rd_val = reg2_o;
            8'd3: rd_val = reg3_o;
            8'd4: rd_val = reg4_i;
            8'd5: rd_val = reg5_i;
            8'd6: rd_val = reg6_i;
            8'd7: rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            bit_cnt    <= '0;
            rx_sh      <= '0;
            tx_sh      <= '0;
            rw         <= 1'b0;
            first_byte <= 1'b0;
            mack       <= 1'b0;
        end else if (start_c) begin
            state   <= S_ADDR;
            bit_cnt <= '0;
            sda_o   <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            unique case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end
                S_ADDR: begin
                    if (scl_rise && bit_cnt < 4'd8) begin
                        rx_sh   <= {rx_sh[6:0], sda_f};
                        bit_cnt <= bit_cnt + 4'd1;
                    end else if (scl_fall && bit_cnt == 4'd8) begin
                        if (rx_sh[7:1] == DEV_ADDR) begin
                            rw    <= rx_sh[0];
                            sda_o <= 1'b0;
                            state <= S_ADDR_ACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end
                S_ADDR_ACK: begin
                    if (scl_fall) begin
                        if (rw) begin
                            tx_sh   <= rd_val;
                            sda_o   <= rd_val[7];
                            ptr     <= ptr + 8'd1;
                            bit_cnt <= '0;
                            state   <= S_RD;
                        end else begin
                            sda_o      <= 1'b1;
                            bit_cnt    <= '0;
                            first_byte <= 1'b1;
                            state      <= S_WR;
                        end
                    end
                end
                S_WR: begin
                    if (scl_rise && bit_cnt < 4'd8) begin
                        rx_sh   <= {rx_sh[6:0], sda_f};
                        bit_cnt <= bit_cnt + 4'd1;
                    end else if (scl_fall && bit_cnt == 4'd8) begin
                        sda_o <= 1'b0;
                        state <= S_WR_ACK;
                        if (first_byte) begin
                            ptr <= rx_byte;
                        end else begin
                            unique case (ptr)
                                8'd0: reg0_o <= rx_byte;
                                8'd1: reg1_o <= rx_byte;
                                8'd2: reg2_o <= rx_byte;
                                8'd3: reg3_o <= rx_byte;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                    end
                end
                S_WR_ACK: begin
                    if (scl_fall) begin
                        sda_o      <= 1'b1;
                        bit_cnt    <= '0;
                        first_byte <= 1'b0;
                        state      <= S_WR;
                    end
                end
                S_RD: begin
                    if (scl_fall) begin
                        if (bit_cnt == 4'd7) begin
                            sda_o <= 1'b1;
                            state <= S_RD_ACK;
                        end else begin
                            sda_o   <= tx_sh[6];
                            tx_sh   <= {tx_sh[6:0], 1'b0};
                            bit_cnt <= bit_cnt + 4'd1;
                        end
                    end
                end
                S_RD_ACK: begin
                    if (scl_rise) begin
                        mack <= ~sda_f;
                    end else if (scl_fall) begin
                        if (mack) begin
                            tx_sh   <= rd_val;
                            sda_o   <= rd_val[7];
                            ptr     <= ptr + 8'd1;
                            bit_cnt <= '0;
                            state   <= S_RD;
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
endmodule
