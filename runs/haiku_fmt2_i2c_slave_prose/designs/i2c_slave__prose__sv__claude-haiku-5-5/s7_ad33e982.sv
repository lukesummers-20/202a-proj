module i2c_slave_filt (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       d1;
    logic       d2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            d1   <= 1'b1;
            d2   <= 1'b1;
            dout <= 1'b1;
            cnt  <= 3'd0;
        end else begin
            d1 <= din;
            d2 <= d1;
            if (d2 == dout) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                dout <= d2;
                cnt  <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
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
        S_RX,
        S_RXACK_DRV,
        S_RXACK_HOLD,
        S_TX,
        S_TXREL,
        S_TXACK
    } state_t;

    state_t state;

    logic       scl_s;
    logic       sda_s;
    logic       scl_p;
    logic       sda_p;
    logic       scl_r;
    logic       scl_f;
    logic       sda_rise;
    logic       sda_fall;
    logic       start_c;
    logic       stop_c;
    logic [7:0] rx_byte;

    logic [2:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] txshift;
    logic [7:0] ptr;
    logic [7:0] r0;
    logic [7:0] r1;
    logic [7:0] r2;
    logic [7:0] r3;
    logic       addr_phase;
    logic       is_read;
    logic       first_wr;
    logic       sda_q;

    logic [7:0] rd_val;

    i2c_slave_filt u_scl_filt (
        .clk  (clk),
        .rst  (rst),
        .din  (scl),
        .dout (scl_s)
    );

    i2c_slave_filt u_sda_filt (
        .clk  (clk),
        .rst  (rst),
        .din  (sda_i),
        .dout (sda_s)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_s;
            sda_p <= sda_s;
        end
    end

    always_comb begin
        scl_r    = scl_s & ~scl_p;
        scl_f    = ~scl_s & scl_p;
        sda_fall = ~sda_s & sda_p;
        sda_rise = sda_s & ~sda_p;
        start_c  = sda_fall & scl_s;
        stop_c   = sda_rise & scl_s;
        rx_byte  = {shreg[6:0], sda_s};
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

    assign sda_o  = sda_q;
    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_q      <= 1'b1;
            ptr        <= 8'd0;
            r0         <= 8'd0;
            r1         <= 8'd0;
            r2         <= 8'd0;
            r3         <= 8'd0;
            bitcnt     <= 3'd0;
            shreg      <= 8'd0;
            txshift    <= 8'd0;
            addr_phase <= 1'b0;
            is_read    <= 1'b0;
            first_wr   <= 1'b0;
        end else if (start_c) begin
            state      <= S_RX;
            bitcnt     <= 3'd0;
            addr_phase <= 1'b1;
            sda_q      <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_q <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until next START
                end

                S_RX: begin
                    if (scl_r) begin
                        shreg  <= {shreg[6:0], sda_s};
                        bitcnt <= bitcnt + 3'd1;
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            if (addr_phase) begin
                                if (rx_byte[7:1] == 7'h3C) begin
                                    is_read  <= rx_byte[0];
                                    first_wr <= 1'b1;
                                    state    <= S_RXACK_DRV;
                                end else begin
                                    state <= S_IDLE;
                                end
                            end else begin
                                state <= S_RXACK_DRV;
                                if (first_wr) begin
                                    ptr      <= rx_byte;
                                    first_wr <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0: r0 <= rx_byte;
                                        8'd1: r1 <= rx_byte;
                                        8'd2: r2 <= rx_byte;
                                        8'd3: r3 <= rx_byte;
                                        default: ;
                                    endcase
                                end
                            end
                        end
                    end
                end

                S_RXACK_DRV: begin
                    if (scl_f) begin
                        sda_q <= 1'b0;   // acknowledge
                        state <= S_RXACK_HOLD;
                    end
                end

                S_RXACK_HOLD: begin
                    if (scl_f) begin
                        if (addr_phase) begin
                            addr_phase <= 1'b0;
                            if (is_read) begin
                                state    <= S_TX;
                                sda_q    <= rd_val[7];
                                txshift  <= {rd_val[6:0], 1'b0};
                            end else begin
                                state <= S_RX;
                                sda_q <= 1'b1;
                            end
                        end else begin
                            state <= S_RX;
                            sda_q <= 1'b1;
                        end
                    end
                end

                S_TX: begin
                    if (scl_r) begin
                        bitcnt <= bitcnt + 3'd1;
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            ptr    <= ptr + 8'd1;
                            state  <= S_TXREL;
                        end
                    end else if (scl_f) begin
                        sda_q   <= txshift[7];
                        txshift <= {txshift[6:0], 1'b0};
                    end
                end

                S_TXREL: begin
                    if (scl_f) begin
                        sda_q <= 1'b1;   // release for master ack
                        state <= S_TXACK;
                    end
                end

                S_TXACK: begin
                    if (scl_r) begin
                        if (sda_s) begin
                            // master NACK: stop sending until next START
                            state <= S_IDLE;
                        end
                    end else if (scl_f) begin
                        // master ACK: send next byte
                        sda_q   <= rd_val[7];
                        txshift <= {rd_val[6:0], 1'b0};
                        state   <= S_TX;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
