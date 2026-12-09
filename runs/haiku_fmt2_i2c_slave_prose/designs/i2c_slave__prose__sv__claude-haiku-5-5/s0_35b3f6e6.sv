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
        S_RXACK  = 3'd2,
        S_RXACK2 = 3'd3,
        S_TX     = 3'd4,
        S_TXACK  = 3'd5
    } state_t;

    typedef enum logic [1:0] {
        R_ADDR = 2'd0,
        R_PTR  = 2'd1,
        R_DATA = 2'd2
    } role_t;

    state_t      state;
    role_t       role;
    logic [7:0]  sh;
    logic [7:0]  rxb;
    logic [3:0]  bitcnt;
    logic [7:0]  ptr;
    logic        ackm;

    logic [7:0]  r0, r1, r2, r3;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    logic scl_rise, scl_fall, sda_fall, sda_rise, start_c, stop_c;
    logic [7:0] rx_byte;
    logic [7:0] rd_val;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            scl_f   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sda_f   <= 1'b1;
            sda_cnt <= 3'd0;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end

            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        sda_fall = ~sda_f & sda_p;
        sda_rise = sda_f & ~sda_p;
        start_c  = sda_fall & scl_f;
        stop_c   = sda_rise & scl_f;
    end

    always_comb begin
        rx_byte = {sh[6:0], sda_f};
    end

    always_comb begin
        case (ptr)
            8'd0:    rd_val = r0;
            8'd1:    rd_val = r1;
            8'd2:    rd_val = r2;
            8'd3:    rd_val = r3;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            role   <= R_ADDR;
            sh     <= 8'd0;
            rxb    <= 8'd0;
            bitcnt <= 4'd0;
            ptr    <= 8'd0;
            ackm   <= 1'b0;
            sda_o  <= 1'b1;
            r0     <= 8'd0;
            r1     <= 8'd0;
            r2     <= 8'd0;
            r3     <= 8'd0;
        end else if (start_c) begin
            state  <= S_RX;
            role   <= R_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until next START
                end

                S_RX: begin
                    if (scl_rise) begin
                        sh     <= rx_byte;
                        bitcnt <= bitcnt + 4'd1;
                        if (bitcnt == 4'd7) begin
                            rxb    <= rx_byte;
                            bitcnt <= 4'd0;
                            state  <= S_RXACK;
                            if (role == R_PTR) begin
                                ptr <= rx_byte;
                            end else if (role == R_DATA) begin
                                case (ptr)
                                    8'd0: r0 <= rx_byte;
                                    8'd1: r1 <= rx_byte;
                                    8'd2: r2 <= rx_byte;
                                    8'd3: r3 <= rx_byte;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                end

                S_RXACK: begin
                    if (scl_fall) begin
                        if (role == R_ADDR) begin
                            if (rxb[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                state <= S_RXACK2;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            sda_o <= 1'b0;
                            state <= S_RXACK2;
                        end
                    end
                end

                S_RXACK2: begin
                    if (scl_fall) begin
                        if (role == R_ADDR) begin
                            if (rxb[0]) begin
                                // read transfer: send register selected by pointer
                                sda_o  <= rd_val[7];
                                sh     <= {rd_val[6:0], 1'b0};
                                bitcnt <= 4'd1;
                                ptr    <= ptr + 8'd1;
                                state  <= S_TX;
                            end else begin
                                role   <= R_PTR;
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= S_RX;
                            end
                        end else if (role == R_PTR) begin
                            role   <= R_DATA;
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= S_RX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_TXACK;
                        end else begin
                            sda_o  <= sh[7];
                            sh     <= {sh[6:0], 1'b0};
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                S_TXACK: begin
                    if (scl_rise) begin
                        ackm <= ~sda_f;
                    end
                    if (scl_fall) begin
                        if (ackm) begin
                            sda_o  <= rd_val[7];
                            sh     <= {rd_val[6:0], 1'b0};
                            bitcnt <= 4'd1;
                            ptr    <= ptr + 8'd1;
                            state  <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

endmodule
