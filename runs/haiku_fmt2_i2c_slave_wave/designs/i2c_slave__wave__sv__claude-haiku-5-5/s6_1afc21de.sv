module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            q   <= 1'b1;
            cnt <= 3'd0;
        end else if (d == q) begin
            cnt <= 3'd0;
        end else if (cnt == 3'd4) begin
            q   <= d;
            cnt <= 3'd0;
        end else begin
            cnt <= cnt + 3'd1;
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
        S_ACKD,
        S_ACKW,
        S_TXLOAD,
        S_TX,
        S_TXACK
    } state_t;

    state_t state;

    // synchronizers
    logic scl_m, scl_s, sda_m, sda_s;
    // filtered inputs
    logic scl_f, sda_f;
    // previous filtered values
    logic scl_p, sda_p;

    logic start_c, stop_c, scl_rise, scl_fall;

    logic [7:0] shreg;
    logic [7:0] tx_sh;
    logic [7:0] ptr;
    logic [3:0] bcnt;
    logic       is_addr;
    logic       ptr_pending;
    logic       ack_then_tx;
    logic [7:0] full;
    logic [7:0] rd_byte;

    always_ff @(posedge clk) begin
        scl_m <= scl;
        scl_s <= scl_m;
        sda_m <= sda_i;
        sda_s <= sda_m;
    end

    i2c_glitch_filter u_scl_filt (
        .clk(clk), .rst(rst), .d(scl_s), .q(scl_f)
    );

    i2c_glitch_filter u_sda_filt (
        .clk(clk), .rst(rst), .d(sda_s), .q(sda_f)
    );

    always_comb begin
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        full     = {shreg[6:0], sda_f};
    end

    always_comb begin
        case (ptr)
            8'd0:    rd_byte = reg0_o;
            8'd1:    rd_byte = reg1_o;
            8'd2:    rd_byte = reg2_o;
            8'd3:    rd_byte = reg3_o;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        scl_p <= scl_f;
        sda_p <= sda_f;

        if (rst) begin
            state       <= S_IDLE;
            sda_o       <= 1'b1;
            ptr         <= 8'd0;
            reg0_o      <= 8'd0;
            reg1_o      <= 8'd0;
            reg2_o      <= 8'd0;
            reg3_o      <= 8'd0;
            bcnt        <= 4'd0;
            shreg       <= 8'd0;
            tx_sh       <= 8'd0;
            is_addr     <= 1'b0;
            ptr_pending <= 1'b0;
            ack_then_tx <= 1'b0;
        end else if (start_c) begin
            state       <= S_RX;
            bcnt        <= 4'd0;
            is_addr     <= 1'b1;
            sda_o       <= 1'b1;
        end else if (stop_c) begin
            state       <= S_IDLE;
            sda_o       <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_RX: begin
                    if (scl_rise) begin
                        shreg <= full;
                        if (bcnt == 4'd7) begin
                            if (is_addr) begin
                                if (full[7:1] == 7'h3C) begin
                                    is_addr     <= 1'b0;
                                    ptr_pending <= ~full[0];
                                    ack_then_tx <= full[0];
                                    state       <= S_ACKD;
                                end else begin
                                    is_addr     <= 1'b0;
                                    state       <= S_IDLE;
                                end
                            end else begin
                                if (ptr_pending) begin
                                    ptr         <= full;
                                    ptr_pending <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= full;
                                        8'd1: reg1_o <= full;
                                        8'd2: reg2_o <= full;
                                        8'd3: reg3_o <= full;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                ack_then_tx <= 1'b0;
                                state       <= S_ACKD;
                            end
                            bcnt <= 4'd0;
                        end else begin
                            bcnt <= bcnt + 4'd1;
                        end
                    end else if (scl_fall) begin
                        sda_o <= 1'b1;
                    end
                end

                S_ACKD: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_ACKW;
                    end
                end

                S_ACKW: begin
                    if (scl_rise) begin
                        bcnt  <= 4'd0;
                        state <= ack_then_tx ? S_TXLOAD : S_RX;
                    end
                end

                S_TXLOAD: begin
                    if (scl_fall) begin
                        sda_o <= rd_byte[7];
                        tx_sh <= {rd_byte[6:0], 1'b0};
                        ptr   <= ptr + 8'd1;
                        bcnt  <= 4'd1;
                        state <= S_TX;
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (bcnt < 4'd8) begin
                            sda_o <= tx_sh[7];
                            tx_sh <= {tx_sh[6:0], 1'b0};
                            bcnt  <= bcnt + 4'd1;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_TXACK;
                        end
                    end
                end

                S_TXACK: begin
                    if (scl_rise) begin
                        if (sda_f == 1'b0)
                            state <= S_TXLOAD;
                        else
                            state <= S_IDLE;
                    end
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
