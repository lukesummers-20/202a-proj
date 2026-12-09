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

    typedef enum logic [2:0] {IDLE, RX, A1, A2, TX, RACK} st_t;
    typedef enum logic [1:0] {K_ADDR, K_PTR, K_DATA} kind_t;

    st_t   state;
    kind_t kind;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [2:0] bitcnt;
    logic       rd;
    logic       mack;

    logic [7:0] regval;
    always_comb begin
        regval = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: regval = reg0_o;
                3'd1: regval = reg1_o;
                3'd2: regval = reg2_o;
                3'd3: regval = reg3_o;
                3'd4: regval = reg4_i;
                3'd5: regval = reg5_i;
                3'd6: regval = reg6_i;
                default: regval = reg7_i;
            endcase
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & sda_p & ~sda_f;
        stop_c   = scl_f & scl_p & ~sda_p & sda_f;
    end

    logic [7:0] rxbyte;
    assign rxbyte = {shift[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1; scl_f <= 1'b1; scl_p <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1; sda_f <= 1'b1; sda_p <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            state  <= IDLE;
            kind   <= K_ADDR;
            sda_o  <= 1'b1;
            ptr    <= 8'h00;
            shift  <= 8'h00;
            bitcnt <= 3'd0;
            rd     <= 1'b0;
            mack   <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            // synchronizers
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;

            // glitch filters: need 5 consecutive differing samples
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end

            // protocol
            if (start_c) begin
                state  <= RX;
                kind   <= K_ADDR;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state <= IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    IDLE: sda_o <= 1'b1;

                    RX: begin
                        if (scl_rise) begin
                            shift <= rxbyte;
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                case (kind)
                                    K_ADDR: begin
                                        if (rxbyte[7:1] == 7'h3C) begin
                                            rd    <= rxbyte[0];
                                            kind  <= K_PTR;
                                            state <= A1;
                                        end else begin
                                            state <= IDLE;
                                        end
                                    end
                                    K_PTR: begin
                                        ptr   <= rxbyte;
                                        kind  <= K_DATA;
                                        state <= A1;
                                    end
                                    default: begin
                                        if (ptr[7:2] == 6'd0) begin
                                            case (ptr[1:0])
                                                2'd0: reg0_o <= rxbyte;
                                                2'd1: reg1_o <= rxbyte;
                                                2'd2: reg2_o <= rxbyte;
                                                default: reg3_o <= rxbyte;
                                            endcase
                                        end
                                        ptr   <= ptr + 8'd1;
                                        state <= A1;
                                    end
                                endcase
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end

                    A1: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= A2;
                        end
                    end

                    A2: begin
                        if (scl_fall) begin
                            if (rd) begin
                                shift  <= regval;
                                sda_o  <= regval[7];
                                bitcnt <= 3'd0;
                                state  <= TX;
                            end else begin
                                sda_o  <= 1'b1;
                                bitcnt <= 3'd0;
                                state  <= RX;
                            end
                        end
                    end

                    TX: begin
                        if (scl_fall) begin
                            if (bitcnt == 3'd7) begin
                                sda_o <= 1'b1;
                                ptr   <= ptr + 8'd1;
                                state <= RACK;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                                shift  <= {shift[6:0], 1'b0};
                                sda_o  <= shift[6];
                            end
                        end
                    end

                    RACK: begin
                        if (scl_rise) begin
                            mack <= ~sda_f;
                        end
                        if (scl_fall) begin
                            if (mack) begin
                                shift  <= regval;
                                sda_o  <= regval[7];
                                bitcnt <= 3'd0;
                                state  <= TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= IDLE;
                            end
                        end
                    end

                    default: begin
                        state <= IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
