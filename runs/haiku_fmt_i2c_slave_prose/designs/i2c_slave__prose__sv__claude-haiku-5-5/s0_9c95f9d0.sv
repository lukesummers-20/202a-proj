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

    typedef enum logic [1:0] {S_IDLE, S_RX, S_TX, S_ACK} state_t;
    typedef enum logic [1:0] {K_ADDR, K_PTR, K_WR, K_RD} kind_t;

    state_t state;
    kind_t  kind;
    logic [3:0] cnt;
    logic [7:0] shreg;
    logic       ackdrv;
    logic       master_ack;
    logic [7:0] ptr;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_d, sda_d;

    // edge events
    logic start_ev, stop_ev, rise_ev, fall_ev;

    function automatic logic [7:0] rd_val(input logic [7:0] p);
        case (p)
            8'd0:    return reg0_o;
            8'd1:    return reg1_o;
            8'd2:    return reg2_o;
            8'd3:    return reg3_o;
            8'd4:    return reg4_i;
            8'd5:    return reg5_i;
            8'd6:    return reg6_i;
            8'd7:    return reg7_i;
            default: return 8'h00;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            scl_d   <= 1'b1;
            sda_d   <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end

            scl_d <= scl_f;
            sda_d <= sda_f;
        end
    end

    always_comb begin
        start_ev = sda_d & ~sda_f & scl_f;
        stop_ev  = ~sda_d & sda_f & scl_f;
        rise_ev  = ~scl_d & scl_f;
        fall_ev  = scl_d & ~scl_f;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            kind       <= K_ADDR;
            cnt        <= 4'd0;
            shreg      <= 8'h00;
            ackdrv     <= 1'b0;
            master_ack <= 1'b0;
            ptr        <= 8'h00;
            sda_o      <= 1'b1;
            reg0_o     <= 8'h00;
            reg1_o     <= 8'h00;
            reg2_o     <= 8'h00;
            reg3_o     <= 8'h00;
        end else begin
            if (start_ev) begin
                state  <= S_RX;
                kind   <= K_ADDR;
                cnt    <= 4'd0;
                ackdrv <= 1'b0;
                sda_o  <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        // ignore everything until START
                    end

                    S_RX: begin
                        if (rise_ev) begin
                            shreg <= {shreg[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                state  <= S_ACK;
                                ackdrv <= 1'b0;
                                cnt    <= 4'd0;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end

                    S_TX: begin
                        if (fall_ev && cnt < 4'd8) begin
                            sda_o <= shreg[7];
                            shreg <= {shreg[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end else if (rise_ev && cnt == 4'd8) begin
                            state  <= S_ACK;
                            ackdrv <= 1'b0;
                            cnt    <= 4'd0;
                        end
                    end

                    S_ACK: begin
                        if (!ackdrv) begin
                            if (fall_ev) begin
                                ackdrv <= 1'b1;
                                case (kind)
                                    K_ADDR: sda_o <= !(shreg[7:1] == 7'h3C);
                                    K_PTR: begin
                                        ptr   <= shreg;
                                        sda_o <= 1'b0;
                                    end
                                    K_WR: begin
                                        sda_o <= 1'b0;
                                        ptr   <= ptr + 8'd1;
                                        if (ptr == 8'd0)      reg0_o <= shreg;
                                        else if (ptr == 8'd1) reg1_o <= shreg;
                                        else if (ptr == 8'd2) reg2_o <= shreg;
                                        else if (ptr == 8'd3) reg3_o <= shreg;
                                    end
                                    K_RD: begin
                                        sda_o <= 1'b1;
                                        ptr   <= ptr + 8'd1;
                                    end
                                    default: sda_o <= 1'b1;
                                endcase
                            end
                        end else begin
                            if (rise_ev && kind == K_RD)
                                master_ack <= !sda_f;
                            if (fall_ev) begin
                                case (kind)
                                    K_ADDR: begin
                                        if (shreg[7:1] == 7'h3C) begin
                                            if (shreg[0]) begin
                                                kind  <= K_RD;
                                                state <= S_TX;
                                                cnt   <= 4'd1;
                                                sda_o <= rd_val(ptr)[7];
                                                shreg <= {rd_val(ptr)[6:0], 1'b0};
                                            end else begin
                                                kind  <= K_PTR;
                                                state <= S_RX;
                                                cnt   <= 4'd0;
                                                sda_o <= 1'b1;
                                            end
                                        end else begin
                                            state <= S_IDLE;
                                            sda_o <= 1'b1;
                                        end
                                    end

                                    K_PTR: begin
                                        kind  <= K_WR;
                                        state <= S_RX;
                                        cnt   <= 4'd0;
                                        sda_o <= 1'b1;
                                    end

                                    K_WR: begin
                                        state <= S_RX;
                                        cnt   <= 4'd0;
                                        sda_o <= 1'b1;
                                    end

                                    K_RD: begin
                                        if (master_ack) begin
                                            state <= S_TX;
                                            cnt   <= 4'd1;
                                            sda_o <= rd_val(ptr)[7];
                                            shreg <= {rd_val(ptr)[6:0], 1'b0};
                                        end else begin
                                            state <= S_IDLE;
                                            sda_o <= 1'b1;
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

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
