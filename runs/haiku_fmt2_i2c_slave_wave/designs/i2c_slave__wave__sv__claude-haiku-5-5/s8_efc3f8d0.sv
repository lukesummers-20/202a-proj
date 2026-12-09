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

    typedef enum logic [2:0] {S_IDLE, S_RX, S_RXACK, S_TX, S_TXACK} state_t;
    state_t state;

    // synchronizers and glitch filter (5-sample stability)
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic [4:0] scl_h, sda_h;
    logic scl_f, sda_f, scl_fp, sda_fp;

    logic [7:0] shift, tx_sr, ptr, rd_val;
    logic [3:0] cnt;
    logic is_addr, is_ptr;
    logic match;
    logic scl_rise, scl_fall, start_ev, stop_ev;

    assign match     = (shift[7:1] == 7'h3C);
    assign scl_rise  = scl_f & ~scl_fp;
    assign scl_fall  = ~scl_f & scl_fp;
    assign start_ev  = scl_f & sda_fp & ~sda_f;
    assign stop_ev   = scl_f & ~sda_fp & sda_f;

    // synchronization and filtering (no reset needed)
    always_ff @(posedge clk) begin
        scl_s1 <= scl;
        scl_s2 <= scl_s1;
        sda_s1 <= sda_i;
        sda_s2 <= sda_s1;
        scl_h  <= {scl_h[3:0], scl_s2};
        sda_h  <= {sda_h[3:0], sda_s2};
        if (&scl_h)        scl_f <= 1'b1;
        else if (~|scl_h)  scl_f <= 1'b0;
        if (&sda_h)        sda_f <= 1'b1;
        else if (~|sda_h)  sda_f <= 1'b0;
        scl_fp <= scl_f;
        sda_fp <= sda_f;
    end

    // read data mux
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

    // protocol control
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            ptr    <= 8'd0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
            cnt    <= 4'd0;
            shift  <= 8'd0;
            tx_sr  <= 8'd0;
            is_addr <= 1'b1;
            is_ptr  <= 1'b1;
        end else if (start_ev) begin
            state   <= S_RX;
            cnt     <= 4'd0;
            is_addr <= 1'b1;
            is_ptr  <= 1'b1;
            sda_o   <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until the next START
                end

                S_RX: begin
                    if (scl_rise) begin
                        shift <= {shift[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end else if (scl_fall && cnt == 4'd8) begin
                        if (is_addr && !match) begin
                            state <= S_IDLE;
                            sda_o <= 1'b1;
                        end else begin
                            state <= S_RXACK;
                            sda_o <= 1'b0;   // acknowledge
                        end
                    end
                end

                S_RXACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                        if (is_addr) begin
                            is_addr <= 1'b0;
                            if (shift[0]) begin
                                // read transfer: start sending register byte
                                state <= S_TX;
                                sda_o <= rd_val[7];
                                tx_sr <= {rd_val[6:0], 1'b0};
                            end else begin
                                state <= S_RX;
                            end
                        end else begin
                            // data byte received in a write transfer
                            state <= S_RX;
                            if (is_ptr) begin
                                ptr    <= shift;
                                is_ptr <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= shift;
                                    8'd1: reg1_o <= shift;
                                    8'd2: reg2_o <= shift;
                                    8'd3: reg3_o <= shift;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (cnt == 4'd7) begin
                            state <= S_TXACK;
                            sda_o <= 1'b1;   // release for master ACK/NACK
                        end else begin
                            sda_o <= tx_sr[7];
                            tx_sr <= {tx_sr[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end
                    end
                end

                S_TXACK: begin
                    if (scl_rise) begin
                        ptr <= ptr + 8'd1;
                        if (sda_f) begin
                            state <= S_IDLE;   // master NACK: stop sending
                        end
                    end else if (scl_fall) begin
                        // master ACKed: send next byte
                        state <= S_TX;
                        sda_o <= rd_val[7];
                        tx_sr <= {rd_val[6:0], 1'b0};
                        cnt   <= 4'd0;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
