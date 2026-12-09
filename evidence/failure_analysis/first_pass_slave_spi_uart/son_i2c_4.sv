module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            cnt  <= 3'd0;
            dout <= 1'b1;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 != dout) begin
                if (cnt == 3'd4) begin
                    dout <= s2;
                    cnt  <= 3'd0;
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
        S_IDLE,
        S_RX_ADDR,
        S_RX_DATA,
        S_ACK_PRE,
        S_ACK_ON,
        S_TX,
        S_RX_MACK
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic start_ev, stop_ev, scl_rise, scl_fall;
    assign start_ev = scl_f & scl_p & sda_p & ~sda_f;
    assign stop_ev  = scl_f & scl_p & ~sda_p & sda_f;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;

    logic [7:0] regs [4];
    logic [7:0] ptr;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [2:0] cnt;
    logic       dir;
    logic       first;

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    logic [7:0] rd_val;
    always_comb begin
        rd_val = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            if (!ptr[2]) begin
                rd_val = regs[ptr[1:0]];
            end else begin
                case (ptr[1:0])
                    2'd0: rd_val = reg4_i;
                    2'd1: rd_val = reg5_i;
                    2'd2: rd_val = reg6_i;
                    default: rd_val = reg7_i;
                endcase
            end
        end
    end

    logic [7:0] rx_byte;
    assign rx_byte = {shift[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p    <= 1'b1;
            sda_p    <= 1'b1;
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            ptr      <= 8'h00;
            shift    <= 8'h00;
            tx       <= 8'h00;
            cnt      <= 3'd0;
            dir      <= 1'b0;
            first    <= 1'b0;
            regs[0]  <= 8'h00;
            regs[1]  <= 8'h00;
            regs[2]  <= 8'h00;
            regs[3]  <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_ev) begin
                state <= S_RX_ADDR;
                cnt   <= 3'd0;
                sda_o <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    S_RX_ADDR: begin
                        shift <= rx_byte;
                        cnt   <= cnt + 3'd1;
                        if (cnt == 3'd7) begin
                            cnt <= 3'd0;
                            if (rx_byte[7:1] == 7'h3C) begin
                                state <= S_ACK_PRE;
                                dir   <= rx_byte[0];
                                first <= ~rx_byte[0];
                            end else begin
                                state <= S_IDLE;
                            end
                        end
                    end
                    S_RX_DATA: begin
                        shift <= rx_byte;
                        cnt   <= cnt + 3'd1;
                        if (cnt == 3'd7) begin
                            cnt   <= 3'd0;
                            state <= S_ACK_PRE;
                            if (first) begin
                                ptr   <= rx_byte;
                                first <= 1'b0;
                            end else begin
                                if (ptr[7:2] == 6'd0)
                                    regs[ptr[1:0]] <= rx_byte;
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                    S_RX_MACK: begin
                        if (sda_f)
                            state <= S_IDLE;
                        else
                            state <= S_ACK_ON;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_ACK_PRE: begin
                        sda_o <= 1'b0;
                        state <= S_ACK_ON;
                    end
                    S_ACK_ON: begin
                        if (dir) begin
                            tx    <= {rd_val[6:0], 1'b0};
                            sda_o <= rd_val[7];
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd0;
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            state <= S_RX_DATA;
                        end
                    end
                    S_TX: begin
                        if (cnt == 3'd7) begin
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            state <= S_RX_MACK;
                        end else begin
                            sda_o <= tx[7];
                            tx    <= {tx[6:0], 1'b0};
                            cnt   <= cnt + 3'd1;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
