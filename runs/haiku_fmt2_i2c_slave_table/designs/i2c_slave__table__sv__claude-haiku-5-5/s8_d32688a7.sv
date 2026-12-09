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
        S_IGN  = 4'd0,   // ignore bus until next START
        S_RXA  = 4'd1,   // receive address byte
        S_AA   = 4'd2,   // address byte received, decide ack (drive at next fall)
        S_AAK  = 4'd3,   // address ack driven
        S_RXP  = 4'd4,   // receive pointer byte
        S_PA   = 4'd5,   // pointer ack pending
        S_PAK  = 4'd6,   // pointer ack driven
        S_RXD  = 4'd7,   // receive write data byte
        S_DA   = 4'd8,   // data ack pending
        S_DAK  = 4'd9,   // data ack driven
        S_RD   = 4'd10,  // transmit read byte
        S_RACK = 4'd11   // wait for master ack/nack of read byte
    } state_t;

    // Synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_fd;
    logic sda_s1, sda_s2, sda_f, sda_fd;
    logic [2:0] scl_cnt, sda_cnt;

    state_t     state;
    logic [2:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] ptr;
    logic [7:0] rx_full;
    logic [7:0] rdv;
    logic       scl_rise, scl_fall, start_c, stop_c;

    always_comb begin
        rx_full  = {shreg[6:0], sda_f};
        scl_rise = scl_f & ~scl_fd;
        scl_fall = ~scl_f & scl_fd;
        start_c  = scl_f & sda_fd & ~sda_f;
        stop_c   = scl_f & ~sda_fd & sda_f;
    end

    function automatic logic [7:0] rd_val(input logic [7:0] a,
                                          input logic [7:0] r0,
                                          input logic [7:0] r1,
                                          input logic [7:0] r2,
                                          input logic [7:0] r3,
                                          input logic [7:0] r4,
                                          input logic [7:0] r5,
                                          input logic [7:0] r6,
                                          input logic [7:0] r7);
        case (a)
            8'd0: rd_val = r0;
            8'd1: rd_val = r1;
            8'd2: rd_val = r2;
            8'd3: rd_val = r3;
            8'd4: rd_val = r4;
            8'd5: rd_val = r5;
            8'd6: rd_val = r6;
            8'd7: rd_val = r7;
            default: rd_val = 8'h00;
        endcase
    endfunction

    always_comb begin
        rdv = rd_val(ptr, reg0_o, reg1_o, reg2_o, reg3_o,
                     reg4_i, reg5_i, reg6_i, reg7_i);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            scl_f   <= 1'b1;
            scl_fd  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sda_f   <= 1'b1;
            sda_fd  <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            state   <= S_IGN;
            bitcnt  <= 3'd0;
            shreg   <= 8'h00;
            ptr     <= 8'h00;
            sda_o   <= 1'b1;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
        end else begin
            // Input synchronization
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // Glitch filter: a level change is accepted only after 5 consecutive differing samples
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

            scl_fd <= scl_f;
            sda_fd <= sda_f;

            // Protocol control
            if (start_c) begin
                state  <= S_RXA;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGN;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_RXA: begin
                        if (scl_rise) begin
                            shreg  <= rx_full;
                            bitcnt <= bitcnt + 3'd1;
                            if (bitcnt == 3'd7) state <= S_AA;
                        end
                    end

                    S_AA: begin
                        if (scl_fall) begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                state <= S_AAK;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGN;
                            end
                        end
                    end

                    S_AAK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            if (shreg[0]) begin
                                // read transfer
                                shreg  <= rdv;
                                ptr    <= ptr + 8'd1;
                                sda_o  <= rdv[7];
                                bitcnt <= 3'd0;
                                state  <= S_RD;
                            end else begin
                                state <= S_RXP;
                            end
                        end
                    end

                    S_RXP: begin
                        if (scl_rise) begin
                            shreg  <= rx_full;
                            bitcnt <= bitcnt + 3'd1;
                            if (bitcnt == 3'd7) begin
                                ptr   <= rx_full;
                                state <= S_PA;
                            end
                        end
                    end

                    S_PA: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_PAK;
                        end
                    end

                    S_PAK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            state <= S_RXD;
                        end
                    end

                    S_RXD: begin
                        if (scl_rise) begin
                            shreg  <= rx_full;
                            bitcnt <= bitcnt + 3'd1;
                            if (bitcnt == 3'd7) begin
                                case (ptr)
                                    8'd0: reg0_o <= rx_full;
                                    8'd1: reg1_o <= rx_full;
                                    8'd2: reg2_o <= rx_full;
                                    8'd3: reg3_o <= rx_full;
                                    default: ;
                                endcase
                                ptr   <= ptr + 8'd1;
                                state <= S_DA;
                            end
                        end
                    end

                    S_DA: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_DAK;
                        end
                    end

                    S_DAK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            state <= S_RXD;
                        end
                    end

                    S_RD: begin
                        if (scl_fall) begin
                            if (bitcnt == 3'd7) begin
                                sda_o <= 1'b1;
                                state <= S_RACK;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                                shreg  <= {shreg[6:0], 1'b0};
                                sda_o  <= shreg[6];
                            end
                        end
                    end

                    S_RACK: begin
                        if (scl_rise && sda_f) begin
                            // master did not acknowledge: stop sending
                            state <= S_IGN;
                        end else if (scl_fall) begin
                            // master acknowledged: send next byte
                            shreg  <= rdv;
                            ptr    <= ptr + 8'd1;
                            sda_o  <= rdv[7];
                            bitcnt <= 3'd0;
                            state  <= S_RD;
                        end
                    end

                    default: begin
                        // S_IGN: nothing until next START
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
