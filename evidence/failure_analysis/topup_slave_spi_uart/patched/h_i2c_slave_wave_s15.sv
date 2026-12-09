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

    typedef enum logic [1:0] {S_IDLE = 2'd0, S_RX = 2'd1, S_TX = 2'd2} state_t;

    state_t state;

    // synchronizers and glitch filter
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic [4:0] scl_hist, sda_hist;
    logic scl_f, sda_f, scl_fp, sda_fp;
    logic scl_rise, scl_fall, start_c, stop_c;

    // protocol state
    logic [3:0] cnt;
    logic [7:0] shreg, txbyte, ptr, rd_val;
    logic addressed, rw, addr_phase, ptr_phase;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1   <= 1'b1;
            scl_s2   <= 1'b1;
            sda_s1   <= 1'b1;
            sda_s2   <= 1'b1;
            scl_hist <= 5'h1f;
            sda_hist <= 5'h1f;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_fp   <= 1'b1;
            sda_fp   <= 1'b1;
        end else begin
            scl_s1   <= scl;
            scl_s2   <= scl_s1;
            sda_s1   <= sda_i;
            sda_s2   <= sda_s1;
            scl_hist <= {scl_hist[3:0], scl_s2};
            sda_hist <= {sda_hist[3:0], sda_s2};
            if (scl_hist == 5'h1f)      scl_f <= 1'b1;
            else if (scl_hist == 5'h00) scl_f <= 1'b0;
            if (sda_hist == 5'h1f)      sda_f <= 1'b1;
            else if (sda_hist == 5'h00) sda_f <= 1'b0;
            scl_fp <= scl_f;
            sda_fp <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_fp;
        scl_fall = ~scl_f & scl_fp;
        start_c  = ~sda_f & sda_fp & scl_f;
        stop_c   = sda_f & ~sda_fp & scl_f;
    end

    // read multiplexer
    always_comb begin
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            cnt        <= 4'd0;
            shreg      <= 8'h00;
            txbyte     <= 8'h00;
            ptr        <= 8'h00;
            addressed  <= 1'b0;
            rw         <= 1'b0;
            addr_phase <= 1'b0;
            ptr_phase  <= 1'b0;
            sda_o      <= 1'b1;
            reg0_o     <= 8'h00;
            reg1_o     <= 8'h00;
            reg2_o     <= 8'h00;
            reg3_o     <= 8'h00;
        end else if (start_c) begin
            state      <= S_RX;
            cnt        <= 4'd0;
            addr_phase <= 1'b1;
            addressed  <= 1'b0;
            sda_o      <= 1'b1;
        end else if (stop_c) begin
            state      <= S_IDLE;
            addressed  <= 1'b0;
            sda_o      <= 1'b1;
        end else begin
            case (state)
                S_RX: begin
                    if (scl_rise && cnt == 4'd8) cnt <= 4'd9; else if (scl_rise && cnt < 4'd8) begin
                        shreg <= {shreg[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            if (addr_phase) begin
                                if (shreg[7:1] == 7'h3C) begin
                                    addressed  <= 1'b1;
                                    rw         <= shreg[0];
                                    addr_phase <= 1'b0;
                                    ptr_phase  <= 1'b1;
                                    sda_o      <= 1'b0;
                                end else begin
                                    state <= S_IDLE;
                                    sda_o <= 1'b1;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                if (ptr_phase) begin
                                    ptr       <= shreg;
                                    ptr_phase <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= shreg;
                                        8'd1: reg1_o <= shreg;
                                        8'd2: reg2_o <= shreg;
                                        8'd3: reg3_o <= shreg;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end else if (cnt == 4'd9) begin
                            cnt   <= 4'd0;
                            sda_o <= 1'b1;
                            if (addressed && rw) begin
                                state  <= S_TX;
                                txbyte <= rd_val;
                                sda_o  <= rd_val[7];
                            end
                        end
                    end
                end

                S_TX: begin
                    if (scl_rise) begin
                        if (cnt < 4'd8) begin
                            cnt <= cnt + 4'd1;
                        end else if (cnt == 4'd8) begin
                            ptr <= ptr + 8'd1;
                            cnt <= 4'd9;
                            if (sda_f) state <= S_IDLE;
                        end
                    end else if (scl_fall) begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= txbyte[3'd7 - cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            cnt    <= 4'd0;
                            txbyte <= rd_val;
                            sda_o  <= rd_val[7];
                        end
                    end
                end

                default: begin
                    // S_IDLE: ignore everything until the next START
                end
            endcase
        end
    end

endmodule
