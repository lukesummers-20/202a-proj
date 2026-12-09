module i2c_sync_in (
    input  logic clk,
    input  logic rst,
    input  logic in,
    output logic out
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            out <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= in;
            s2 <= s1;
            if (s2 == out) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                out <= s2;
                cnt <= 3'd0;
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
    typedef enum logic [3:0] {
        S_IDLE,
        S_RX,
        S_ACKDRV,
        S_ACK9,
        S_ACKREL,
        S_TX,
        S_TXACK9,
        S_TXCONT
    } state_t;

    state_t state;

    logic       scl_f, sda_f;
    logic       scl_p, sda_p;
    logic       scl_rise, scl_fall, start_ev, stop_ev;
    logic [7:0] sr, txsh, ptr, rdv;
    logic [3:0] bitcnt;
    logic       is_addr, ptr_next;

    function automatic logic [7:0] rd_reg(input logic [7:0] p);
        case (p)
            8'd0:    rd_reg = reg0_o;
            8'd1:    rd_reg = reg1_o;
            8'd2:    rd_reg = reg2_o;
            8'd3:    rd_reg = reg3_o;
            8'd4:    rd_reg = reg4_i;
            8'd5:    rd_reg = reg5_i;
            8'd6:    rd_reg = reg6_i;
            8'd7:    rd_reg = reg7_i;
            default: rd_reg = 8'h00;
        endcase
    endfunction

    i2c_sync_in u_scl (.clk(clk), .rst(rst), .in(scl),   .out(scl_f));
    i2c_sync_in u_sda (.clk(clk), .rst(rst), .in(sda_i), .out(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = sda_p & ~sda_f & scl_f;
        stop_ev  = ~sda_p & sda_f & scl_f;
        rdv      = rd_reg(ptr);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            sr       <= 8'h00;
            txsh     <= 8'h00;
            ptr      <= 8'h00;
            bitcnt   <= 4'd0;
            is_addr  <= 1'b0;
            ptr_next <= 1'b0;
            reg0_o   <= 8'h00;
            reg1_o   <= 8'h00;
            reg2_o   <= 8'h00;
            reg3_o   <= 8'h00;
        end else if (start_ev) begin
            state    <= S_RX;
            sda_o    <= 1'b1;
            bitcnt   <= 4'd0;
            is_addr  <= 1'b1;
            ptr_next <= 1'b0;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                // receive 8 bits, sampled on rising edges of scl
                S_RX: begin
                    if (scl_rise) begin
                        sr     <= {sr[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                        if (bitcnt == 4'd7) state <= S_ACKDRV;
                    end
                end

                // falling edge after 8th bit: drive acknowledge
                S_ACKDRV: begin
                    if (scl_fall) begin
                        sda_o <= ~(is_addr & (sr[7:1] != 7'h3C));
                        state <= S_ACK9;
                    end
                end

                // 9th pulse rising edge: commit data byte
                S_ACK9: begin
                    if (scl_rise) begin
                        if (!is_addr) begin
                            if (ptr_next) begin
                                ptr      <= sr;
                                ptr_next <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= sr;
                                    8'd1: reg1_o <= sr;
                                    8'd2: reg2_o <= sr;
                                    8'd3: reg3_o <= sr;
                                    default: ;
                                endcase
                            end
                        end
                        state <= S_ACKREL;
                    end
                end

                // falling edge after 9th pulse: release line, choose next phase
                S_ACKREL: begin
                    if (scl_fall) begin
                        bitcnt  <= 4'd0;
                        is_addr <= 1'b0;
                        if (is_addr) begin
                            if (sr[7:1] == 7'h3C) begin
                                if (sr[0]) begin
                                    // read transfer: send first byte
                                    sda_o  <= rdv[7];
                                    txsh   <= {rdv[6:0], 1'b0};
                                    bitcnt <= 4'd1;
                                    state  <= S_TX;
                                end else begin
                                    ptr_next <= 1'b1;
                                    sda_o    <= 1'b1;
                                    state    <= S_RX;
                                end
                            end else begin
                                // not our address: ignore until next START
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RX;
                        end
                    end
                end

                // transmit 8 bits on falling edges
                S_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_TXACK9;
                        end else begin
                            sda_o  <= txsh[7];
                            txsh   <= {txsh[6:0], 1'b0};
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                // 9th pulse: sample master acknowledge, advance pointer
                S_TXACK9: begin
                    if (scl_rise) begin
                        ptr <= ptr + 8'd1;
                        if (sda_f == 1'b0) state <= S_TXCONT;
                        else               state <= S_IDLE;
                    end
                end

                // next byte of a read transfer
                S_TXCONT: begin
                    if (scl_fall) begin
                        sda_o  <= rdv[7];
                        txsh   <= {rdv[6:0], 1'b0};
                        bitcnt <= 4'd1;
                        state  <= S_TX;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
