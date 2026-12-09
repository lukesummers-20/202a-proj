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

    typedef enum logic [2:0] {IDLE, RX, ACKW, ACKD, TX, ACKR} state_t;
    state_t state;

    // input synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_d, sda_d;
    logic [2:0] scl_cnt, sda_cnt;

    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [2:0] bitcnt;
    logic       addr_phase, is_read, got_ptr, ack, mack;

    logic [7:0] r0, r1, r2, r3;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_d;
    assign scl_fall = ~scl_f & scl_d;
    assign start_c  = scl_f & sda_d & ~sda_f;
    assign stop_c   = scl_f & ~sda_d & sda_f;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0: rd_data = r0;
            8'd1: rd_data = r1;
            8'd2: rd_data = r2;
            8'd3: rd_data = r3;
            8'd4: rd_data = reg4_i;
            8'd5: rd_data = reg5_i;
            8'd6: rd_data = reg6_i;
            8'd7: rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    logic [7:0] rx_byte;
    assign rx_byte = {shreg[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f <= 1'b1; sda_f <= 1'b1;
            scl_d <= 1'b1; sda_d <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
            state <= IDLE;
            sda_o <= 1'b1;
            r0 <= 8'h00; r1 <= 8'h00; r2 <= 8'h00; r3 <= 8'h00;
            ptr <= 8'h00;
            shreg <= 8'h00;
            txsh <= 8'h00;
            bitcnt <= 3'd0;
            addr_phase <= 1'b0;
            is_read <= 1'b0;
            got_ptr <= 1'b0;
            ack <= 1'b0;
            mack <= 1'b0;
        end else begin
            // synchronizers
            scl_s1 <= scl; scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;

            // glitch filters: need 5 consecutive differing cycles
            if (scl_s2 == scl_f) scl_cnt <= 3'd0;
            else if (scl_cnt == 3'd4) begin
                scl_f <= scl_s2;
                scl_cnt <= 3'd0;
            end else scl_cnt <= scl_cnt + 3'd1;

            if (sda_s2 == sda_f) sda_cnt <= 3'd0;
            else if (sda_cnt == 3'd4) begin
                sda_f <= sda_s2;
                sda_cnt <= 3'd0;
            end else sda_cnt <= sda_cnt + 3'd1;

            scl_d <= scl_f;
            sda_d <= sda_f;

            if (start_c) begin
                state <= RX;
                bitcnt <= 3'd0;
                shreg <= 8'h00;
                addr_phase <= 1'b1;
                got_ptr <= 1'b0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    RX: begin
                        if (scl_rise) begin
                            shreg <= rx_byte;
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                state <= ACKW;
                                if (addr_phase) begin
                                    ack <= (rx_byte[7:1] == 7'h3C);
                                    is_read <= rx_byte[0];
                                    addr_phase <= 1'b0;
                                end else begin
                                    ack <= 1'b1;
                                    if (!is_read) begin
                                        if (!got_ptr) begin
                                            ptr <= rx_byte;
                                            got_ptr <= 1'b1;
                                        end else begin
                                            ptr <= ptr + 8'd1;
                                            if (ptr[7:2] == 6'd0) begin
                                                case (ptr[1:0])
                                                    2'd0: r0 <= rx_byte;
                                                    2'd1: r1 <= rx_byte;
                                                    2'd2: r2 <= rx_byte;
                                                    default: r3 <= rx_byte;
                                                endcase
                                            end
                                        end
                                    end
                                end
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end
                    ACKW: begin
                        if (scl_fall) begin
                            if (ack) begin
                                sda_o <= 1'b0;
                                state <= ACKD;
                            end else begin
                                sda_o <= 1'b1;
                                state <= IDLE;
                            end
                        end
                    end
                    ACKD: begin
                        if (scl_fall) begin
                            if (is_read) begin
                                sda_o <= rd_data[7];
                                txsh <= {rd_data[6:0], 1'b0};
                                ptr <= ptr + 8'd1;
                                bitcnt <= 3'd0;
                                state <= TX;
                            end else begin
                                sda_o <= 1'b1;
                                bitcnt <= 3'd0;
                                state <= RX;
                            end
                        end
                    end
                    TX: begin
                        if (scl_fall) begin
                            if (bitcnt == 3'd7) begin
                                sda_o <= 1'b1;
                                state <= ACKR;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                                sda_o <= txsh[7];
                                txsh <= {txsh[6:0], 1'b0};
                            end
                        end
                    end
                    ACKR: begin
                        if (scl_rise) mack <= ~sda_f;
                        if (scl_fall) begin
                            if (mack) begin
                                sda_o <= rd_data[7];
                                txsh <= {rd_data[6:0], 1'b0};
                                ptr <= ptr + 8'd1;
                                bitcnt <= 3'd0;
                                mack <= 1'b0;
                                state <= TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= IDLE;
                            end
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
