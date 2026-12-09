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

    typedef enum logic [2:0] {S_IDLE, S_RX, S_ACKO, S_TX, S_ACKI} state_t;
    state_t state;

    // Synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_d, sda_d;
    logic [2:0] scl_cnt, sda_cnt;

    // Edge events
    logic scl_rise, scl_fall, sda_rise, sda_fall, start_ev, stop_ev;

    logic [3:0] bcnt;
    logic [7:0] shreg, txsh, ptr, rdata_v;
    logic in_addr, ptr_pending;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_d  <= 1'b1; sda_d  <= 1'b1;
            scl_cnt <= '0;  sda_cnt <= '0;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_d  <= scl_f;
            sda_d  <= sda_f;
            // SCL filter: change only after 5 consecutive differing samples
            if (scl_s2 == scl_f) begin
                scl_cnt <= '0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= '0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end
            // SDA filter
            if (sda_s2 == sda_f) begin
                sda_cnt <= '0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= '0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        sda_rise = sda_f & ~sda_d;
        sda_fall = ~sda_f & sda_d;
        start_ev = sda_fall & scl_f;
        stop_ev  = sda_rise & scl_f;
    end

    // Read data selected by pointer
    always_comb begin
        case (ptr)
            8'd0:    rdata_v = reg0_o;
            8'd1:    rdata_v = reg1_o;
            8'd2:    rdata_v = reg2_o;
            8'd3:    rdata_v = reg3_o;
            8'd4:    rdata_v = reg4_i;
            8'd5:    rdata_v = reg5_i;
            8'd6:    rdata_v = reg6_i;
            8'd7:    rdata_v = reg7_i;
            default: rdata_v = 8'h00;
        endcase
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state       <= S_IDLE;
            sda_o       <= 1'b1;
            bcnt        <= '0;
            shreg       <= '0;
            txsh        <= '0;
            ptr         <= '0;
            in_addr     <= 1'b0;
            ptr_pending <= 1'b0;
            reg0_o      <= '0;
            reg1_o      <= '0;
            reg2_o      <= '0;
            reg3_o      <= '0;
        end else if (start_ev) begin
            state       <= S_RX;
            bcnt        <= '0;
            in_addr     <= 1'b1;
            sda_o       <= 1'b1;
            ptr_pending <= 1'b0;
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
                        shreg <= {shreg[6:0], sda_f};
                        bcnt  <= bcnt + 4'd1;
                    end else if (scl_fall && bcnt == 4'd8) begin
                        bcnt <= '0;
                        if (in_addr) begin
                            if (shreg[7:1] == 7'h3C) begin
                                state <= S_ACKO;
                                sda_o <= 1'b0;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end else begin
                            state <= S_ACKO;
                            sda_o <= 1'b0;
                        end
                    end
                end

                S_ACKO: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        if (in_addr) begin
                            in_addr <= 1'b0;
                            if (shreg[0]) begin
                                // Read transfer: send first byte from pointer
                                state <= S_TX;
                                sda_o <= rdata_v[7];
                                txsh  <= {rdata_v[6:0], 1'b0};
                                bcnt  <= 4'd1;
                            end else begin
                                // Write transfer: next byte is the pointer
                                state       <= S_RX;
                                bcnt        <= '0;
                                ptr_pending <= 1'b1;
                            end
                        end else begin
                            state <= S_RX;
                            bcnt  <= '0;
                            if (ptr_pending) begin
                                ptr         <= shreg;
                                ptr_pending <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                            end
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (bcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_ACKI;
                            bcnt  <= '0;
                        end else begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                            bcnt  <= bcnt + 4'd1;
                        end
                    end
                end

                S_ACKI: begin
                    if (scl_rise) begin
                        ptr <= ptr + 8'd1;
                        if (sda_f) begin
                            state <= S_IDLE;
                        end
                    end else if (scl_fall) begin
                        sda_o <= rdata_v[7];
                        txsh  <= {rdata_v[6:0], 1'b0};
                        bcnt  <= 4'd1;
                        state <= S_TX;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
