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

    typedef enum logic [2:0] {IGN, RX_ADDR, RX_PTR, RX_DATA, TX} state_t;
    state_t state;

    // synchronizers + glitch filters (need 5 consecutive equal samples to change)
    logic [1:0] scl_sync, sda_sync;
    logic [3:0] scl_hist, sda_hist;
    logic       scl_f, sda_f, scl_prev, sda_prev;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync <= 2'b11;
            sda_sync <= 2'b11;
            scl_hist <= 4'b1111;
            sda_hist <= 4'b1111;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
        end else begin
            scl_sync <= {scl_sync[0], scl};
            sda_sync <= {sda_sync[0], sda_i};
            scl_hist <= {scl_hist[2:0], scl_sync[1]};
            sda_hist <= {sda_hist[2:0], sda_sync[1]};
            if (scl_sync[1] && (&scl_hist))        scl_f <= 1'b1;
            else if (!scl_sync[1] && !(|scl_hist)) scl_f <= 1'b0;
            if (sda_sync[1] && (&sda_hist))        sda_f <= 1'b1;
            else if (!sda_sync[1] && !(|sda_hist)) sda_f <= 1'b0;
        end
    end

    logic start_c, stop_c, scl_rise, scl_fall;
    always_comb begin
        start_c  = scl_f && sda_prev && !sda_f;
        stop_c   = scl_f && !sda_prev && sda_f;
        scl_rise = scl_f && !scl_prev;
        scl_fall = !scl_f && scl_prev;
    end

    logic [7:0] ptr, shift, txbyte, rdval, rxbyte;
    logic [3:0] cnt;
    logic       rw, mack;

    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
        rxbyte = {shift[6:0], sda_f};
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= IGN;
            sda_o    <= 1'b1;
            cnt      <= 4'd0;
            ptr      <= 8'd0;
            shift    <= 8'd0;
            txbyte   <= 8'd0;
            rw       <= 1'b0;
            mack     <= 1'b0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            reg0_o   <= 8'd0;
            reg1_o   <= 8'd0;
            reg2_o   <= 8'd0;
            reg3_o   <= 8'd0;
        end else begin
            scl_prev <= scl_f;
            sda_prev <= sda_f;
            if (start_c) begin
                state <= RX_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= IGN;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    RX_ADDR, RX_PTR, RX_DATA: begin
                        if (cnt < 4'd8) begin
                            shift <= rxbyte;
                            cnt   <= cnt + 4'd1;
                            if (cnt == 4'd7) begin
                                case (state)
                                    RX_ADDR: begin
                                        if (rxbyte[7:1] == 7'h3C) rw <= rxbyte[0];
                                        else state <= IGN;
                                    end
                                    RX_PTR: begin
                                        ptr   <= rxbyte;
                                        state <= RX_DATA;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: reg0_o <= rxbyte;
                                            8'd1: reg1_o <= rxbyte;
                                            8'd2: reg2_o <= rxbyte;
                                            8'd3: reg3_o <= rxbyte;
                                            default: ;
                                        endcase
                                        ptr <= ptr + 8'd1;
                                    end
                                endcase
                            end
                        end else if (cnt == 4'd8) begin
                            cnt <= 4'd9;
                        end
                    end
                    TX: begin
                        if (cnt < 4'd8) cnt <= cnt + 4'd1;
                        else if (cnt == 4'd8) begin
                            mack <= ~sda_f;
                            cnt  <= 4'd9;
                        end
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    RX_ADDR, RX_PTR, RX_DATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (state == RX_ADDR) begin
                                if (rw) begin
                                    state  <= TX;
                                    txbyte <= rdval;
                                    sda_o  <= rdval[7];
                                    ptr    <= ptr + 8'd1;
                                end else begin
                                    state <= RX_PTR;
                                    sda_o <= 1'b1;
                                end
                            end else begin
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    TX: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= txbyte[3'd7 - cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            if (mack) begin
                                txbyte <= rdval;
                                sda_o  <= rdval[7];
                                ptr    <= ptr + 8'd1;
                                cnt    <= 4'd0;
                            end else begin
                                state <= IGN;
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                            end
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
