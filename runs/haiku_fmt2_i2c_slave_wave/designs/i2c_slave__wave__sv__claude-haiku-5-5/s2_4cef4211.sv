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

    typedef enum logic [0:0] {ST_IDLE = 1'b0, ST_BYTE = 1'b1} state_t;

    state_t    state;
    logic      scl_s1, scl_s2, sda_s1, sda_s2;
    logic      scl_f, sda_f, scl_fp, sda_fp;
    logic [2:0] scl_cnt, sda_cnt;
    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] ptr;
    logic       isaddr;
    logic       tx;
    logic       ptrphase;
    logic       ack_ok;
    logic [7:0] rd_data;

    // Read mux for the register selected by the pointer
    always_comb begin
        case (ptr)
            8'd0:    rd_data = reg0_o;
            8'd1:    rd_data = reg1_o;
            8'd2:    rd_data = reg2_o;
            8'd3:    rd_data = reg3_o;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= ST_IDLE;
            sda_o    <= 1'b1;
            cnt      <= 4'd0;
            shift    <= 8'd0;
            ptr      <= 8'd0;
            isaddr   <= 1'b0;
            tx       <= 1'b0;
            ptrphase <= 1'b0;
            ack_ok   <= 1'b0;
            reg0_o   <= 8'd0;
            reg1_o   <= 8'd0;
            reg2_o   <= 8'd0;
            reg3_o   <= 8'd0;
            scl_s1   <= 1'b1;
            scl_s2   <= 1'b1;
            sda_s1   <= 1'b1;
            sda_s2   <= 1'b1;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_fp   <= 1'b1;
            sda_fp   <= 1'b1;
            scl_cnt  <= 3'd0;
            sda_cnt  <= 3'd0;
        end else begin
            // Synchronizers
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // Glitch filters: a level must persist for 5 consecutive samples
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

            scl_fp <= scl_f;
            sda_fp <= sda_f;

            if (scl_f && sda_fp && !sda_f) begin
                // START (also repeated START): begin a new address byte
                state    <= ST_BYTE;
                cnt      <= 4'd0;
                isaddr   <= 1'b1;
                tx       <= 1'b0;
                sda_o    <= 1'b1;
            end else if (scl_f && !sda_fp && sda_f) begin
                // STOP
                state    <= ST_IDLE;
                sda_o    <= 1'b1;
            end else if (state == ST_BYTE) begin
                if (scl_fp && !scl_f) begin
                    // Falling edge of scl
                    if (cnt < 4'd8) begin
                        if (tx) begin
                            sda_o <= rd_data[3'd7 - cnt[2:0]];
                        end
                    end else if (cnt == 4'd8) begin
                        if (isaddr) begin
                            if (shift[7:1] == 7'h3C) begin
                                sda_o    <= 1'b0;
                                tx       <= shift[0];
                                ptrphase <= 1'b1;
                            end else begin
                                state <= ST_IDLE;
                                sda_o <= 1'b1;
                            end
                        end else if (tx) begin
                            sda_o <= 1'b1;
                        end else begin
                            sda_o <= 1'b0;
                            if (ptrphase) begin
                                ptr      <= shift;
                                ptrphase <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= shift;
                                    8'd1: reg1_o <= shift;
                                    8'd2: reg2_o <= shift;
                                    8'd3: reg3_o <= shift;
                                    default: ;
                                endcase
                            end
                        end
                    end else begin
                        // cnt == 9: end of acknowledge bit
                        cnt <= 4'd0;
                        if (isaddr) begin
                            isaddr <= 1'b0;
                            if (tx) begin
                                sda_o <= rd_data[7];
                            end else begin
                                sda_o <= 1'b1;
                            end
                        end else if (tx) begin
                            if (ack_ok) begin
                                sda_o <= rd_data[7];
                            end else begin
                                state <= ST_IDLE;
                                sda_o <= 1'b1;
                            end
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end
                end else if (!scl_fp && scl_f) begin
                    // Rising edge of scl
                    if (cnt < 4'd8) begin
                        shift <= {shift[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end else if (cnt == 4'd8) begin
                        ack_ok <= ~sda_f;
                        if (tx && !isaddr) begin
                            ptr <= ptr + 8'd1;
                        end
                        cnt <= 4'd9;
                    end
                end
            end
        end
    end

endmodule
