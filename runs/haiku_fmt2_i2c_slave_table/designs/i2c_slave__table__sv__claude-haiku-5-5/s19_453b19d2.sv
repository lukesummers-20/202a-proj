module i2c_sync_filter (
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
        S_WAIT,   // ignoring bus until START
        S_ADDR,   // receiving address byte
        S_RX,     // receiving data byte from master
        S_ACKD,   // ack bit: prepare (drive low at next scl fall)
        S_ACKH,   // ack bit: driven, released at next scl fall
        S_TX,     // transmitting byte to master
        S_MACK    // waiting for master ack/nack bit
    } state_t;

    state_t state;

    // Filtered inputs
    logic scl_f;
    logic sda_f;

    i2c_sync_filter u_scl_filt (
        .clk(clk), .rst(rst), .d(scl), .q(scl_f)
    );
    i2c_sync_filter u_sda_filt (
        .clk(clk), .rst(rst), .d(sda_i), .q(sda_f)
    );

    // Edge detection
    logic scl_prev;
    logic sda_prev;
    logic scl_rise;
    logic scl_fall;
    logic start_ev;
    logic stop_ev;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_prev <= scl_f;
            sda_prev <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        start_ev = scl_f & sda_prev & ~sda_f;
        stop_ev  = scl_f & ~sda_prev & sda_f;
    end

    // Datapath registers
    logic [7:0] sh;        // receive shift register
    logic [3:0] bitcnt;
    logic [7:0] ptr;
    logic       is_read;
    logic       rx_first;
    logic [7:0] tx_sh;
    logic       mack;
    logic [7:0] r0;
    logic [7:0] r1;
    logic [7:0] r2;
    logic [7:0] r3;

    logic [7:0] rx_byte;
    always_comb begin
        rx_byte = {sh[6:0], sda_f};
    end

    function automatic logic [7:0] rd_mux(input logic [7:0] a);
        case (a)
            8'd0:    rd_mux = r0;
            8'd1:    rd_mux = r1;
            8'd2:    rd_mux = r2;
            8'd3:    rd_mux = r3;
            8'd4:    rd_mux = reg4_i;
            8'd5:    rd_mux = reg5_i;
            8'd6:    rd_mux = reg6_i;
            8'd7:    rd_mux = reg7_i;
            default: rd_mux = 8'h00;
        endcase
    endfunction

    logic [7:0] tmp_byte;

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_WAIT;
            sda_o    <= 1'b1;
            sh       <= 8'd0;
            bitcnt   <= 4'd0;
            ptr      <= 8'd0;
            is_read  <= 1'b0;
            rx_first <= 1'b0;
            tx_sh    <= 8'd0;
            mack     <= 1'b0;
            r0       <= 8'd0;
            r1       <= 8'd0;
            r2       <= 8'd0;
            r3       <= 8'd0;
            tmp_byte <= 8'd0;
        end else if (start_ev) begin
            state  <= S_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (stop_ev) begin
            state <= S_WAIT;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_WAIT: begin
                    sda_o <= 1'b1;
                end

                S_ADDR, S_RX: begin
                    if (scl_rise) begin
                        sh     <= {sh[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                        if (bitcnt == 4'd7) begin
                            if (state == S_ADDR) begin
                                if (rx_byte[7:1] == 7'h3C) begin
                                    is_read  <= rx_byte[0];
                                    rx_first <= ~rx_byte[0];
                                    state    <= S_ACKD;
                                end else begin
                                    state <= S_WAIT;
                                end
                            end else begin
                                if (rx_first) begin
                                    ptr      <= rx_byte;
                                    rx_first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0:    r0 <= rx_byte;
                                        8'd1:    r1 <= rx_byte;
                                        8'd2:    r2 <= rx_byte;
                                        8'd3:    r3 <= rx_byte;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                state <= S_ACKD;
                            end
                        end
                    end
                end

                S_ACKD: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_ACKH;
                    end
                end

                S_ACKH: begin
                    if (scl_fall) begin
                        if (is_read) begin
                            tmp_byte <= rd_mux(ptr);
                            ptr      <= ptr + 8'd1;
                            sda_o    <= rd_mux(ptr)[7];
                            tx_sh    <= {rd_mux(ptr)[6:0], 1'b0};
                            bitcnt   <= 4'd0;
                            state    <= S_TX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_rise) begin
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_MACK;
                        end else begin
                            sda_o <= tx_sh[7];
                            tx_sh <= {tx_sh[6:0], 1'b0};
                        end
                    end
                end

                S_MACK: begin
                    if (scl_rise) begin
                        mack <= ~sda_f;
                    end else if (scl_fall) begin
                        if (mack) begin
                            tmp_byte <= rd_mux(ptr);
                            ptr      <= ptr + 8'd1;
                            sda_o    <= rd_mux(ptr)[7];
                            tx_sh    <= {rd_mux(ptr)[6:0], 1'b0};
                            bitcnt   <= 4'd0;
                            state    <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_WAIT;
                        end
                    end
                end

                default: begin
                    state <= S_WAIT;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

endmodule
