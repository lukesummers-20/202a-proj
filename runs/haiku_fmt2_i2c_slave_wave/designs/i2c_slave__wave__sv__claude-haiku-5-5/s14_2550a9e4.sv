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
        ST_IDLE  = 3'd0,
        ST_RX    = 3'd1,
        ST_ACK   = 3'd2,
        ST_ACK2  = 3'd3,
        ST_TX    = 3'd4,
        ST_TXACK = 3'd5,
        ST_TXLOAD= 3'd6
    } state_t;

    state_t state;

    // ---------------- Input synchronizer and glitch filter ----------------
    logic scl_m, scl_s, scl_f, scl_fp;
    logic sda_m, sda_s, sda_f, sda_fp;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_m   <= 1'b1;
            scl_s   <= 1'b1;
            scl_f   <= 1'b1;
            scl_fp  <= 1'b1;
            scl_cnt <= 3'd0;
            sda_m   <= 1'b1;
            sda_s   <= 1'b1;
            sda_f   <= 1'b1;
            sda_fp  <= 1'b1;
            sda_cnt <= 3'd0;
        end else begin
            scl_m  <= scl;
            scl_s  <= scl_m;
            scl_fp <= scl_f;
            if (scl_s == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            sda_m  <= sda_i;
            sda_s  <= sda_m;
            sda_fp <= sda_f;
            if (sda_s == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    logic scl_rise, scl_fall, start_ev, stop_ev;
    always_comb begin
        scl_rise = scl_f & ~scl_fp;
        scl_fall = ~scl_f & scl_fp;
        start_ev = sda_fp & ~sda_f & scl_f;
        stop_ev  = ~sda_fp & sda_f & scl_f;
    end

    // ---------------- Protocol state machine ----------------
    logic [7:0] ptr;
    logic [2:0] bcnt;
    logic [7:0] sh;
    logic [7:0] txsh;
    logic       is_addr;
    logic       rd;
    logic       wr_first;
    logic [7:0] rd_byte;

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
        if (rst) begin
            state    <= ST_IDLE;
            sda_o    <= 1'b1;
            ptr      <= 8'd0;
            bcnt     <= 3'd0;
            sh       <= 8'd0;
            txsh     <= 8'd0;
            is_addr  <= 1'b0;
            rd       <= 1'b0;
            wr_first <= 1'b0;
            reg0_o   <= 8'd0;
            reg1_o   <= 8'd0;
            reg2_o   <= 8'd0;
            reg3_o   <= 8'd0;
        end else if (start_ev) begin
            state   <= ST_RX;
            sda_o   <= 1'b1;
            bcnt    <= 3'd0;
            is_addr <= 1'b1;
        end else if (stop_ev) begin
            state <= ST_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                ST_IDLE: begin
                    // ignore everything until next START
                end

                ST_RX: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (bcnt == 3'd7) begin
                            state <= ST_ACK;
                        end else begin
                            bcnt <= bcnt + 3'd1;
                        end
                    end
                end

                ST_ACK: begin
                    if (scl_fall) begin
                        if (is_addr) begin
                            if (sh[7:1] == 7'h3C) begin
                                sda_o    <= 1'b0;
                                rd       <= sh[0];
                                wr_first <= 1'b1;
                                is_addr  <= 1'b0;
                                state    <= ST_ACK2;
                            end else begin
                                sda_o   <= 1'b1;
                                is_addr <= 1'b0;
                                state   <= ST_IDLE;
                            end
                        end else begin
                            // data byte in write mode: always acknowledged
                            sda_o <= 1'b0;
                            if (wr_first) begin
                                ptr      <= sh;
                                wr_first <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= sh;
                                    8'd1: reg1_o <= sh;
                                    8'd2: reg2_o <= sh;
                                    8'd3: reg3_o <= sh;
                                    default: ;
                                endcase
                            end
                            state <= ST_ACK2;
                        end
                    end
                end

                ST_ACK2: begin
                    if (scl_fall) begin
                        bcnt <= 3'd0;
                        if (rd) begin
                            sda_o <= rd_byte[7];
                            txsh  <= {rd_byte[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            state <= ST_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= ST_RX;
                        end
                    end
                end

                ST_TX: begin
                    if (scl_fall) begin
                        if (bcnt == 3'd7) begin
                            sda_o <= 1'b1;
                            state <= ST_TXACK;
                        end else begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                            bcnt  <= bcnt + 3'd1;
                        end
                    end
                end

                ST_TXACK: begin
                    if (scl_rise) begin
                        if (sda_f) begin
                            state <= ST_IDLE;   // master NACK
                        end else begin
                            state <= ST_TXLOAD; // master ACK
                        end
                    end
                end

                ST_TXLOAD: begin
                    if (scl_fall) begin
                        sda_o <= rd_byte[7];
                        txsh  <= {rd_byte[6:0], 1'b0};
                        ptr   <= ptr + 8'd1;
                        bcnt  <= 3'd0;
                        state <= ST_TX;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
