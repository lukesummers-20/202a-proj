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

    typedef enum logic [2:0] {S_IDLE, S_RXB, S_ACKTX, S_TXB, S_ACKRX} state_t;
    typedef enum logic [1:0] {PH_ADDR, PH_PTR, PH_DATA} phase_t;

    state_t state;
    phase_t phase;

    // input synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_d, sda_d;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_d  <= 1'b1; sda_d  <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_d <= scl_f;
            sda_d <= sda_f;
            if (scl_s2 == scl_f) scl_cnt <= 3'd0;
            else if (scl_cnt == 3'd4) begin scl_f <= scl_s2; scl_cnt <= 3'd0; end
            else scl_cnt <= scl_cnt + 3'd1;
            if (sda_s2 == sda_f) sda_cnt <= 3'd0;
            else if (sda_cnt == 3'd4) begin sda_f <= sda_s2; sda_cnt <= 3'd0; end
            else sda_cnt <= sda_cnt + 3'd1;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start_c  = sda_d & ~sda_f & scl_f;
        stop_c   = ~sda_d & sda_f & scl_f;
    end

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [3:0] bitcnt;
    logic       is_read;
    logic       m_nack;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0: rd_data = reg0_o;
            8'd1: rd_data = reg1_o;
            8'd2: rd_data = reg2_o;
            8'd3: rd_data = reg3_o;
            8'd4: rd_data = reg4_i;
            8'd5: rd_data = reg5_i;
            8'd6: rd_data = reg6_i;
            8'd7: rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            phase   <= PH_ADDR;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            shift   <= 8'd0;
            bitcnt  <= 4'd0;
            is_read <= 1'b0;
            m_nack  <= 1'b0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end
                S_RXB: begin
                    if (scl_rise && bitcnt < 4'd8) begin
                        shift  <= {shift[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end
                    if (scl_fall && bitcnt == 4'd8) begin
                        case (phase)
                            PH_ADDR: begin
                                if (shift[7:1] == 7'h3C) begin
                                    sda_o   <= 1'b0;
                                    is_read <= shift[0];
                                    state   <= S_ACKTX;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end
                            PH_PTR: begin
                                ptr   <= shift;
                                sda_o <= 1'b0;
                                state <= S_ACKTX;
                            end
                            default: begin
                                case (ptr)
                                    8'd0: reg0_o <= shift;
                                    8'd1: reg1_o <= shift;
                                    8'd2: reg2_o <= shift;
                                    8'd3: reg3_o <= shift;
                                    default: ;
                                endcase
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b0;
                                state <= S_ACKTX;
                            end
                        endcase
                    end
                end
                S_ACKTX: begin
                    if (scl_fall) begin
                        if (phase == PH_ADDR && is_read) begin
                            sda_o  <= rd_data[7];
                            shift  <= {rd_data[6:0], 1'b0};
                            bitcnt <= 4'd0;
                            state  <= S_TXB;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= S_RXB;
                            if (phase == PH_ADDR) phase <= PH_PTR;
                            else                  phase <= PH_DATA;
                        end
                    end
                end
                S_TXB: begin
                    if (scl_fall) begin
                        if (bitcnt == 4'd7) begin
                            sda_o  <= 1'b1;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd0;
                            m_nack <= 1'b0;
                            state  <= S_ACKRX;
                        end else begin
                            sda_o  <= shift[7];
                            shift  <= {shift[6:0], 1'b0};
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end
                S_ACKRX: begin
                    sda_o <= 1'b1;
                    if (scl_rise) m_nack <= sda_f;
                    if (scl_fall) begin
                        if (!m_nack) begin
                            sda_o  <= rd_data[7];
                            shift  <= {rd_data[6:0], 1'b0};
                            bitcnt <= 4'd0;
                            state  <= S_TXB;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end
                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase

            // START / STOP override everything
            if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end
            if (start_c) begin
                state  <= S_RXB;
                phase  <= PH_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end
        end
    end

endmodule
