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
        S_ACKHI,
        S_TX,
        S_TXACK,
        S_TXACK2,
        S_IGN
    } state_t;

    // Input synchronisation and glitch filter (5-sample majority-of-stability)
    logic [1:0] scl_sync, sda_sync;
    logic [4:0] scl_hist, sda_hist;
    logic       scl_f, sda_f, scl_p, sda_p;

    logic scl_rise, scl_fall, start_ev, stop_ev;

    state_t     state;
    logic [3:0] cnt;
    logic [7:0] shreg, txsh, ptr;
    logic       is_addr, is_rd, wfirst, ack_in;

    logic [7:0] r0, r1, r2, r3;

    // Read multiplexer
    function automatic logic [7:0] rd_val(input logic [7:0] a,
                                          input logic [7:0] q0,
                                          input logic [7:0] q1,
                                          input logic [7:0] q2,
                                          input logic [7:0] q3,
                                          input logic [7:0] i4,
                                          input logic [7:0] i5,
                                          input logic [7:0] i6,
                                          input logic [7:0] i7);
        case (a)
            8'd0:    rd_val = q0;
            8'd1:    rd_val = q1;
            8'd2:    rd_val = q2;
            8'd3:    rd_val = q3;
            8'd4:    rd_val = i4;
            8'd5:    rd_val = i5;
            8'd6:    rd_val = i6;
            8'd7:    rd_val = i7;
            default: rd_val = 8'h00;
        endcase
    endfunction

    logic [7:0] rd_cur;
    assign rd_cur = rd_val(ptr, r0, r1, r2, r3, reg4_i, reg5_i, reg6_i, reg7_i);

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_ev = (~sda_f & sda_p) & scl_f;
    assign stop_ev  = (sda_f & ~sda_p) & scl_f;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync <= 2'b11;
            sda_sync <= 2'b11;
            scl_hist <= 5'h1F;
            sda_hist <= 5'h1F;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_p    <= 1'b1;
            sda_p    <= 1'b1;
            state    <= S_IDLE;
            cnt      <= 4'd0;
            shreg    <= 8'h00;
            txsh     <= 8'h00;
            ptr      <= 8'h00;
            is_addr  <= 1'b0;
            is_rd    <= 1'b0;
            wfirst   <= 1'b0;
            ack_in   <= 1'b0;
            sda_o    <= 1'b1;
            r0       <= 8'h00;
            r1       <= 8'h00;
            r2       <= 8'h00;
            r3       <= 8'h00;
        end else begin
            // synchronisers
            scl_sync <= {scl_sync[0], scl};
            sda_sync <= {sda_sync[0], sda_i};
            // glitch filters: change only after 5 identical consecutive samples
            scl_hist <= {scl_hist[3:0], scl_sync[1]};
            sda_hist <= {sda_hist[3:0], sda_sync[1]};
            if (scl_hist == 5'h1F)      scl_f <= 1'b1;
            else if (scl_hist == 5'h00) scl_f <= 1'b0;
            if (sda_hist == 5'h1F)      sda_f <= 1'b1;
            else if (sda_hist == 5'h00) sda_f <= 1'b0;
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_ev) begin
                state   <= S_RX;
                cnt     <= 4'd0;
                is_addr <= 1'b1;
                is_rd   <= 1'b0;
                wfirst  <= 1'b0;
                sda_o   <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_IGN: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (scl_rise) begin
                            shreg <= {shreg[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                state <= S_ACKD;
                                cnt   <= 4'd0;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end

                    S_ACKD: begin
                        if (scl_fall) begin
                            if (is_addr) begin
                                if (shreg[7:1] == 7'h3C) begin
                                    sda_o   <= 1'b0;
                                    is_addr <= 1'b0;
                                    is_rd   <= shreg[0];
                                    wfirst  <= ~shreg[0];
                                    state   <= S_ACKHI;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IGN;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_ACKHI;
                                if (wfirst) begin
                                    ptr    <= shreg;
                                    wfirst <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0: r0 <= shreg;
                                        8'd1: r1 <= shreg;
                                        8'd2: r2 <= shreg;
                                        8'd3: r3 <= shreg;
                                        default: ;
                                    endcase
                                end
                            end
                        end
                    end

                    S_ACKHI: begin
                        if (scl_fall) begin
                            if (is_rd) begin
                                sda_o <= rd_cur[7];
                                txsh  <= {rd_cur[6:0], 1'b0};
                                ptr   <= ptr + 8'd1;
                                cnt   <= 4'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_TXACK;
                            end else begin
                                sda_o <= txsh[7];
                                txsh  <= {txsh[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end

                    S_TXACK: begin
                        if (scl_rise) begin
                            ack_in <= ~sda_f;
                            state  <= S_TXACK2;
                        end
                    end

                    S_TXACK2: begin
                        if (scl_fall) begin
                            if (ack_in) begin
                                sda_o <= rd_cur[7];
                                txsh  <= {rd_cur[6:0], 1'b0};
                                ptr   <= ptr + 8'd1;
                                cnt   <= 4'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGN;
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
