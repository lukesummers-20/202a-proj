module i2c_glitch_filter (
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
        S_IDLE = 3'd0,
        S_RX   = 3'd1,
        S_ACKD = 3'd2,
        S_ACKR = 3'd3,
        S_TX   = 3'd4,
        S_ACKI = 3'd5,
        S_TXP  = 3'd6
    } state_t;

    state_t     st;
    logic [2:0] cnt;
    logic [7:0] shreg;
    logic [7:0] tx_sh;
    logic [7:0] ptr;
    logic       addr_phase;
    logic       rd;
    logic       first;
    logic       scl_p;
    logic       sda_p;

    logic scl_f;
    logic sda_f;

    logic       rise;
    logic       fall;
    logic       start_ev;
    logic       stop_ev;
    logic [7:0] rx_byte;
    logic [7:0] rd_byte;

    i2c_glitch_filter u_scl_filt (
        .clk(clk), .rst(rst), .d(scl), .q(scl_f)
    );

    i2c_glitch_filter u_sda_filt (
        .clk(clk), .rst(rst), .d(sda_i), .q(sda_f)
    );

    always_comb begin
        rise     = scl_f & ~scl_p;
        fall     = ~scl_f & scl_p;
        start_ev = scl_f & sda_p & ~sda_f;
        stop_ev  = scl_f & ~sda_p & sda_f;
        rx_byte  = {shreg[6:0], sda_f};
    end

    always_comb begin
        case (ptr[2:0])
            3'd0:    rd_byte = reg0_o;
            3'd1:    rd_byte = reg1_o;
            3'd2:    rd_byte = reg2_o;
            3'd3:    rd_byte = reg3_o;
            3'd4:    rd_byte = reg4_i;
            3'd5:    rd_byte = reg5_i;
            3'd6:    rd_byte = reg6_i;
            default: rd_byte = reg7_i;
        endcase
        if (ptr[7:3] != 5'd0) rd_byte = 8'h00;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            st         <= S_IDLE;
            sda_o      <= 1'b1;
            scl_p      <= 1'b1;
            sda_p      <= 1'b1;
            cnt        <= 3'd0;
            shreg      <= 8'h00;
            tx_sh      <= 8'h00;
            ptr        <= 8'h00;
            addr_phase <= 1'b0;
            rd         <= 1'b0;
            first      <= 1'b0;
            reg0_o     <= 8'h00;
            reg1_o     <= 8'h00;
            reg2_o     <= 8'h00;
            reg3_o     <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_ev) begin
                st         <= S_RX;
                cnt        <= 3'd0;
                addr_phase <= 1'b1;
                sda_o      <= 1'b1;
            end else if (stop_ev) begin
                st    <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (st)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (rise) begin
                            if (cnt == 3'd7) begin
                                cnt <= 3'd0;
                                if (addr_phase) begin
                                    addr_phase <= 1'b0;
                                    if (rx_byte[7:1] == 7'h3C) begin
                                        rd    <= rx_byte[0];
                                        first <= 1'b1;
                                        st    <= S_ACKD;
                                    end else begin
                                        st <= S_IDLE;
                                    end
                                end else begin
                                    st <= S_ACKD;
                                    if (first) begin
                                        ptr   <= rx_byte;
                                        first <= 1'b0;
                                    end else begin
                                        case (ptr[2:0])
                                            3'd0: if (ptr[7:3] == 5'd0 && ptr[2] == 1'b0) reg0_o <= rx_byte;
                                            3'd1: if (ptr[7:3] == 5'd0 && ptr[2] == 1'b0) reg1_o <= rx_byte;
                                            3'd2: if (ptr[7:3] == 5'd0 && ptr[2] == 1'b0) reg2_o <= rx_byte;
                                            3'd3: if (ptr[7:3] == 5'd0 && ptr[2] == 1'b0) reg3_o <= rx_byte;
                                            default: ;
                                        endcase
                                        ptr <= ptr + 8'd1;
                                    end
                                end
                            end else begin
                                shreg <= rx_byte;
                                cnt   <= cnt + 3'd1;
                            end
                        end
                    end

                    S_ACKD: begin
                        if (fall) begin
                            sda_o <= 1'b0;
                            st    <= S_ACKR;
                        end
                    end

                    S_ACKR: begin
                        if (fall) begin
                            if (rd) begin
                                sda_o <= rd_byte[7];
                                tx_sh <= {rd_byte[6:0], 1'b0};
                                ptr   <= ptr + 8'd1;
                                cnt   <= 3'd1;
                                st    <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 3'd0;
                                st    <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (fall) begin
                            if (cnt == 3'd7 && tx_sh == 8'h00 && 1'b0) begin
                                // unreachable placeholder to keep structure clear
                                st <= S_IDLE;
                            end
                            if (cnt == 3'd0) begin
                                sda_o <= 1'b1;
                                st    <= S_ACKI;
                            end else begin
                                sda_o <= tx_sh[7];
                                tx_sh <= {tx_sh[6:0], 1'b0};
                                cnt   <= cnt + 3'd1;
                                if (cnt == 3'd7) cnt <= 3'd0;
                                if (cnt == 3'd7) begin
                                    // all eight bits driven; next fall releases the line
                                end
                            end
                        end
                    end

                    S_ACKI: begin
                        if (rise) begin
                            if (sda_f == 1'b0) begin
                                tx_sh <= rd_byte;
                                ptr   <= ptr + 8'd1;
                                st    <= S_TXP;
                            end else begin
                                st <= S_IDLE;
                            end
                        end
                    end

                    S_TXP: begin
                        if (fall) begin
                            sda_o <= tx_sh[7];
                            tx_sh <= {tx_sh[6:0], 1'b0};
                            cnt   <= 3'd1;
                            st    <= S_TX;
                        end
                    end

                    default: st <= S_IDLE;
                endcase
            end
        end
    end

endmodule
