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
        S_IDLE, S_RX, S_ACKW, S_ACKH, S_TX, S_TXA_F, S_TXA_R, S_TXN
    } state_t;

    typedef enum logic [1:0] {R_ADDR, R_PTR, R_DATA} role_t;

    state_t state;
    role_t  role;

    // Input synchronisation and glitch filtering
    logic       scl_s1, scl_s2, scl_f;
    logic       sda_s1, sda_s2, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic       scl_prev, sda_prev;

    // Event detection
    logic scl_rise, scl_fall, start_c, stop_c;

    // Datapath
    logic [7:0] sh;
    logic [7:0] ptr;
    logic [7:0] rd_val;
    logic [2:0] cnt;
    logic       isread;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            scl_f   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sda_f   <= 1'b1;
            sda_cnt <= 3'd0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end

            scl_prev <= scl_f;
            sda_prev <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        start_c  = sda_prev & ~sda_f & scl_f;
        stop_c   = ~sda_prev & sda_f & scl_f;
    end

    // Read data source selected by the pointer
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

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            role   <= R_ADDR;
            isread <= 1'b0;
            sda_o  <= 1'b1;
            ptr    <= 8'd0;
            sh     <= 8'd0;
            cnt    <= 3'd0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_c) begin
            state <= S_RX;
            role  <= R_ADDR;
            cnt   <= 3'd0;
        end else if (stop_c) begin
            state <= S_IDLE;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore bus activity until the next START
                end

                S_RX: begin
                    if (scl_rise) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 3'd1;
                        if (cnt == 3'd7) state <= S_ACKW;
                    end
                end

                S_ACKW: begin
                    if (scl_fall) begin
                        case (role)
                            R_ADDR: begin
                                if (sh[7:1] == 7'h3C) begin
                                    sda_o  <= 1'b0;
                                    isread <= sh[0];
                                    role   <= R_PTR;
                                    state  <= S_ACKH;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end

                            R_PTR: begin
                                sda_o <= 1'b0;
                                ptr   <= sh;
                                role  <= R_DATA;
                                state <= S_ACKH;
                            end

                            R_DATA: begin
                                sda_o <= 1'b0;
                                ptr   <= ptr + 8'd1;
                                state <= S_ACKH;
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: reg0_o <= sh;
                                        2'd1: reg1_o <= sh;
                                        2'd2: reg2_o <= sh;
                                        default: reg3_o <= sh;
                                    endcase
                                end
                            end

                            default: state <= S_IDLE;
                        endcase
                    end
                end

                S_ACKH: begin
                    if (scl_fall) begin
                        cnt <= 3'd0;
                        if (isread) begin
                            sda_o <= rd_val[7];
                            sh    <= {rd_val[6:0], 1'b0};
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
                        cnt <= cnt + 3'd1;
                        if (cnt == 3'd7) state <= S_TXA_F;
                    end else if (scl_fall) begin
                        sda_o <= sh[7];
                        sh    <= {sh[6:0], 1'b0};
                    end
                end

                S_TXA_F: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= S_TXA_R;
                    end
                end

                S_TXA_R: begin
                    if (scl_rise) begin
                        if (sda_f == 1'b0) state <= S_TXN;
                        else               state <= S_IDLE;
                    end
                end

                S_TXN: begin
                    if (scl_fall) begin
                        sda_o <= rd_val[7];
                        sh    <= {rd_val[6:0], 1'b0};
                        ptr   <= ptr + 8'd1;
                        cnt   <= 3'd0;
                        state <= S_TX;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
