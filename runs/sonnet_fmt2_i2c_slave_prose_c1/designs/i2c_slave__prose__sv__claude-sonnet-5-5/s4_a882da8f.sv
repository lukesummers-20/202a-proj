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
        S_IDLE  = 3'd0,
        S_RX    = 3'd1,
        S_ACKW  = 3'd2,
        S_ACKH  = 3'd3,
        S_TX    = 3'd4,
        S_MREL  = 3'd5,
        S_MACK  = 3'd6,
        S_MNEXT = 3'd7
    } state_t;

    typedef enum logic [1:0] {
        P_ADDR = 2'd0,
        P_PTR  = 2'd1,
        P_DATA = 2'd2
    } phase_t;

    state_t state;
    phase_t phase;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic [4:0] scl_win, sda_win;
    logic scl_f, sda_f, scl_fd, sda_fd;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_win <= 5'b11111;
            sda_win <= 5'b11111;
            scl_f <= 1'b1; sda_f <= 1'b1;
            scl_fd <= 1'b1; sda_fd <= 1'b1;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_win <= {scl_win[3:0], scl_s2};
            sda_win <= {sda_win[3:0], sda_s2};
            if (scl_win == 5'b11111)      scl_f <= 1'b1;
            else if (scl_win == 5'b00000) scl_f <= 1'b0;
            if (sda_win == 5'b11111)      sda_f <= 1'b1;
            else if (sda_win == 5'b00000) sda_f <= 1'b0;
            scl_fd <= scl_f;
            sda_fd <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_fd;
        scl_fall = ~scl_f & scl_fd;
        start_c  = sda_fd & ~sda_f & scl_f;
        stop_c   = ~sda_fd & sda_f & scl_f;
    end

    logic [7:0] ptr;
    logic [7:0] shreg, txsh;
    logic [2:0] bitcnt;
    logic       rd;
    logic [7:0] rbyte;
    logic [7:0] rdval;

    always_comb begin
        rbyte = {shreg[6:0], sda_f};
        case (ptr)
            8'd0: rdval = reg0_o;
            8'd1: rdval = reg1_o;
            8'd2: rdval = reg2_o;
            8'd3: rdval = reg3_o;
            8'd4: rdval = reg4_i;
            8'd5: rdval = reg5_i;
            8'd6: rdval = reg6_i;
            8'd7: rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            phase  <= P_ADDR;
            sda_o  <= 1'b1;
            ptr    <= 8'h00;
            shreg  <= 8'h00;
            txsh   <= 8'h00;
            bitcnt <= 3'd0;
            rd     <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            if (start_c) begin
                state  <= S_RX;
                phase  <= P_ADDR;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (scl_rise) begin
                            shreg  <= rbyte;
                            bitcnt <= bitcnt + 3'd1;
                            if (bitcnt == 3'd7) begin
                                case (phase)
                                    P_ADDR: begin
                                        if (rbyte[7:1] == 7'h3C) begin
                                            rd    <= rbyte[0];
                                            state <= S_ACKW;
                                        end else begin
                                            state <= S_IDLE;
                                        end
                                    end
                                    P_PTR: begin
                                        ptr   <= rbyte;
                                        phase <= P_DATA;
                                        state <= S_ACKW;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: reg0_o <= rbyte;
                                            8'd1: reg1_o <= rbyte;
                                            8'd2: reg2_o <= rbyte;
                                            8'd3: reg3_o <= rbyte;
                                            default: ;
                                        endcase
                                        ptr   <= ptr + 8'd1;
                                        state <= S_ACKW;
                                    end
                                endcase
                            end
                        end
                    end

                    S_ACKW: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACKH;
                        end
                    end

                    S_ACKH: begin
                        if (scl_fall) begin
                            if (rd && phase == P_ADDR) begin
                                sda_o  <= rdval[7];
                                txsh   <= {rdval[6:0], 1'b0};
                                bitcnt <= 3'd0;
                                state  <= S_TX;
                            end else begin
                                sda_o  <= 1'b1;
                                bitcnt <= 3'd0;
                                if (phase == P_ADDR) phase <= P_PTR;
                                state  <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            if (bitcnt == 3'd7) begin
                                ptr   <= ptr + 8'd1;
                                state <= S_MREL;
                            end
                        end else if (scl_fall) begin
                            sda_o  <= txsh[7];
                            txsh   <= {txsh[6:0], 1'b0};
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end

                    S_MREL: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            state <= S_MACK;
                        end
                    end

                    S_MACK: begin
                        if (scl_rise) begin
                            if (sda_f == 1'b0) state <= S_MNEXT;
                            else               state <= S_IDLE;
                        end
                    end

                    S_MNEXT: begin
                        if (scl_fall) begin
                            sda_o  <= rdval[7];
                            txsh   <= {rdval[6:0], 1'b0};
                            bitcnt <= 3'd0;
                            state  <= S_TX;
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

endmodule
