module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d_async,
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
            s1 <= d_async;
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
        S_RX     = 3'd1,
        S_RXDONE = 3'd2,
        S_ACK    = 3'd3,
        S_TX     = 3'd4,
        S_TXACK  = 3'd5,
        S_TXNEXT = 3'd6
    } state_t;

    typedef enum logic [1:0] {
        M_ADDR = 2'd0,
        M_PTR  = 2'd1,
        M_DATA = 2'd2
    } mode_t;

    state_t state;
    mode_t  mode;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic scl_rise, scl_fall, start_c, stop_c;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d_async(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d_async(sda_i), .q(sda_f));

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & scl_p & sda_p & ~sda_f;
    assign stop_c   = scl_f & scl_p & ~sda_p & sda_f;

    logic [7:0] regs [0:3];
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] txreg;
    logic [3:0] cnt;
    logic       rd;

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0:    rd_data = regs[0];
            8'd1:    rd_data = regs[1];
            8'd2:    rd_data = regs[2];
            8'd3:    rd_data = regs[3];
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    logic [7:0] rx_byte;
    assign rx_byte = {shreg[6:0], sda_f};

    always_ff @(posedge clk) begin
        scl_p <= scl_f;
        sda_p <= sda_f;
        if (rst) begin
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            state   <= S_IDLE;
            mode    <= M_ADDR;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            shreg   <= 8'd0;
            txreg   <= 8'd0;
            cnt     <= 4'd0;
            rd      <= 1'b0;
            regs[0] <= 8'd0;
            regs[1] <= 8'd0;
            regs[2] <= 8'd0;
            regs[3] <= 8'd0;
        end else begin
            if (start_c) begin
                state <= S_RX;
                mode  <= M_ADDR;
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
                            shreg <= rx_byte;
                            if (cnt == 4'd7) begin
                                cnt <= 4'd0;
                                case (mode)
                                    M_ADDR: begin
                                        if (rx_byte[7:1] == 7'h3C) begin
                                            rd    <= rx_byte[0];
                                            mode  <= M_PTR;
                                            state <= S_RXDONE;
                                        end else begin
                                            state <= S_IDLE;
                                        end
                                    end
                                    M_PTR: begin
                                        ptr   <= rx_byte;
                                        mode  <= M_DATA;
                                        state <= S_RXDONE;
                                    end
                                    default: begin
                                        if (ptr[7:2] == 6'd0)
                                            regs[ptr[1:0]] <= rx_byte;
                                        ptr   <= ptr + 8'd1;
                                        state <= S_RXDONE;
                                    end
                                endcase
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end

                    S_RXDONE: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK;
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            if (rd) begin
                                txreg <= rd_data;
                                sda_o <= rd_data[7];
                                ptr   <= ptr + 8'd1;
                                cnt   <= 4'd0;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_TXACK;
                            end else begin
                                sda_o <= txreg[6];
                                txreg <= {txreg[6:0], 1'b0};
                            end
                        end
                    end

                    S_TXACK: begin
                        sda_o <= 1'b1;
                        if (scl_rise) begin
                            if (!sda_f)
                                state <= S_TXNEXT;
                            else
                                state <= S_IDLE;
                        end
                    end

                    S_TXNEXT: begin
                        if (scl_fall) begin
                            txreg <= rd_data;
                            sda_o <= rd_data[7];
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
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
