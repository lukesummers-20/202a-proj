module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            cnt <= 3'd0;
            q   <= 1'b1;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q)
                cnt <= 3'd0;
            else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
            end else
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
    typedef enum logic [3:0] {
        S_IDLE,
        S_RX,
        S_ACK_DRV,
        S_ACK_HI,
        S_ACK_LO,
        S_TX,
        S_TX_REL,
        S_TX_ACK,
        S_TX_NEXT
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_d, sda_d;
    logic scl_rise, scl_fall, start_ev, stop_ev;
    logic [7:0] sh, tx_sh, ptr, r0, r1, r2, r3;
    logic [7:0] byte_now, rdv;
    logic [2:0] bcnt;
    logic is_addr, got_ptr, rd_mode, ack_r;

    i2c_filt u_scl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt u_sda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_d <= 1'b1;
            sda_d <= 1'b1;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start_ev = ~sda_f & sda_d & scl_f;
        stop_ev  = sda_f & ~sda_d & scl_f;
        byte_now = {sh[6:0], sda_f};
    end

    always_comb begin
        case (ptr)
            8'd0:    rdv = r0;
            8'd1:    rdv = r1;
            8'd2:    rdv = r2;
            8'd3:    rdv = r3;
            8'd4:    rdv = reg4_i;
            8'd5:    rdv = reg5_i;
            8'd6:    rdv = reg6_i;
            8'd7:    rdv = reg7_i;
            default: rdv = 8'h00;
        endcase
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            r0      <= 8'd0;
            r1      <= 8'd0;
            r2      <= 8'd0;
            r3      <= 8'd0;
            sh      <= 8'd0;
            tx_sh   <= 8'd0;
            bcnt    <= 3'd0;
            is_addr <= 1'b0;
            got_ptr <= 1'b0;
            rd_mode <= 1'b0;
            ack_r   <= 1'b1;
        end else if (start_ev) begin
            state   <= S_RX;
            sda_o   <= 1'b1;
            bcnt    <= 3'd0;
            is_addr <= 1'b1;
            got_ptr <= 1'b0;
            rd_mode <= 1'b0;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_RX: begin
                    if (scl_rise) begin
                        sh   <= {sh[6:0], sda_f};
                        bcnt <= bcnt + 3'd1;
                        if (bcnt == 3'd7) begin
                            if (is_addr) begin
                                is_addr <= 1'b0;
                                if (byte_now[7:1] == 7'h3C) begin
                                    ack_r   <= 1'b0;
                                    rd_mode <= byte_now[0];
                                    state   <= S_ACK_DRV;
                                end else begin
                                    ack_r <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end else begin
                                ack_r <= 1'b0;
                                state <= S_ACK_DRV;
                                if (!got_ptr) begin
                                    ptr     <= byte_now;
                                    got_ptr <= 1'b1;
                                end else begin
                                    if (ptr < 8'd4) begin
                                        case (ptr[1:0])
                                            2'd0: r0 <= byte_now;
                                            2'd1: r1 <= byte_now;
                                            2'd2: r2 <= byte_now;
                                            default: r3 <= byte_now;
                                        endcase
                                    end
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end
                end

                S_ACK_DRV: begin
                    if (scl_fall) begin
                        sda_o <= ack_r;
                        state <= S_ACK_HI;
                    end
                end

                S_ACK_HI: begin
                    if (scl_rise)
                        state <= S_ACK_LO;
                end

                S_ACK_LO: begin
                    if (scl_fall) begin
                        bcnt <= 3'd0;
                        if (rd_mode) begin
                            sda_o <= rdv[7];
                            tx_sh <= {rdv[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_rise) begin
                        bcnt <= bcnt + 3'd1;
                        if (bcnt == 3'd7)
                            state <= S_TX_REL;
                    end else if (scl_fall) begin
                        sda_o <= tx_sh[7];
                        tx_sh <= {tx_sh[6:0], 1'b0};
                    end
                end

                S_TX_REL: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= S_TX_ACK;
                    end
                end

                S_TX_ACK: begin
                    if (scl_rise) begin
                        if (sda_f)
                            state <= S_IDLE;
                        else
                            state <= S_TX_NEXT;
                    end
                end

                S_TX_NEXT: begin
                    if (scl_fall) begin
                        sda_o <= rdv[7];
                        tx_sh <= {rdv[6:0], 1'b0};
                        ptr   <= ptr + 8'd1;
                        bcnt  <= 3'd0;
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

endmodule
