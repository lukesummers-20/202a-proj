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
        S_IDLE,     // waiting for START (also ignoring transfer)
        S_ADDR,     // receiving address byte
        S_AACK,     // address matched: next fall drives ACK
        S_AACKHI,   // ACK pulse; next fall starts data phase
        S_WR_BYTE,  // receiving a data byte from master
        S_WR_ACK,   // next fall drives ACK for written byte
        S_WR_ACKHI, // ACK pulse; next fall commits write
        S_RD_BYTE,  // sending a byte to master
        S_RD_ACK,   // waiting for master ACK/NACK (sampled on rise)
        S_RD_NEXT   // master ACKed; next fall starts next byte
    } state_t;

    state_t state;

    // Synchronizers and glitch filters (a level must persist for 5 clk cycles)
    logic scl_s1, scl_s2, scl_f, scl_prev;
    logic sda_s1, sda_s2, sda_f, sda_prev;
    logic [2:0] scl_cnt, sda_cnt;

    // Edge events
    logic scl_rise, scl_fall, start_ev, stop_ev;

    // Datapath
    logic [7:0] sh;      // receive shift register
    logic [7:0] abyte;   // {sh[6:0], sda_f}: byte being completed
    logic [7:0] rxb;     // completed write byte
    logic [7:0] tx;      // transmit shift register
    logic [3:0] cnt;     // bit counter
    logic       rw;      // direction bit of address
    logic       first;   // next write byte is the pointer byte
    logic [7:0] ptr;     // register pointer
    logic [7:0] rdata;   // register selected by pointer

    // ---------------- Input filtering ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1   <= 1'b1;
            scl_s2   <= 1'b1;
            scl_f    <= 1'b1;
            scl_cnt  <= 3'd0;
            sda_s1   <= 1'b1;
            sda_s2   <= 1'b1;
            sda_f    <= 1'b1;
            sda_cnt  <= 3'd0;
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
        start_ev = sda_prev & ~sda_f & scl_f;
        stop_ev  = ~sda_prev & sda_f & scl_f;
    end

    always_comb begin
        abyte = {sh[6:0], sda_f};
    end

    // Register read mux
    always_comb begin
        case (ptr)
            8'd0:    rdata = reg0_o;
            8'd1:    rdata = reg1_o;
            8'd2:    rdata = reg2_o;
            8'd3:    rdata = reg3_o;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    // ---------------- Protocol state machine ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            sh     <= 8'd0;
            rxb    <= 8'd0;
            tx     <= 8'd0;
            rw     <= 1'b0;
            first  <= 1'b0;
            ptr    <= 8'd0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_ev) begin
            state <= S_ADDR;
            cnt   <= 4'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_ADDR: begin
                    if (scl_rise) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            if (abyte[7:1] == 7'h3C) begin
                                rw    <= abyte[0];
                                state <= S_AACK;
                            end else begin
                                state <= S_IDLE;
                            end
                        end
                    end
                end

                S_AACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_AACKHI;
                    end
                end

                S_AACKHI: begin
                    if (scl_fall) begin
                        if (rw) begin
                            sda_o <= rdata[7];
                            tx    <= {rdata[6:0], 1'b0};
                            cnt   <= 4'd1;
                            state <= S_RD_BYTE;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            first <= 1'b1;
                            state <= S_WR_BYTE;
                        end
                    end
                end

                S_WR_BYTE: begin
                    if (scl_rise) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            rxb   <= abyte;
                            state <= S_WR_ACK;
                        end
                    end
                end

                S_WR_ACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_WR_ACKHI;
                    end
                end

                S_WR_ACKHI: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                        state <= S_WR_BYTE;
                        if (first) begin
                            ptr   <= rxb;
                            first <= 1'b0;
                        end else begin
                            ptr <= ptr + 8'd1;
                            if (ptr[7:2] == 6'd0) begin
                                case (ptr[1:0])
                                    2'd0: reg0_o <= rxb;
                                    2'd1: reg1_o <= rxb;
                                    2'd2: reg2_o <= rxb;
                                    default: reg3_o <= rxb;
                                endcase
                            end
                        end
                    end
                end

                S_RD_BYTE: begin
                    if (scl_fall) begin
                        if (cnt < 4'd8) begin
                            sda_o <= tx[7];
                            tx    <= {tx[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RD_ACK;
                        end
                    end
                end

                S_RD_ACK: begin
                    if (scl_rise) begin
                        ptr <= ptr + 8'd1;
                        if (sda_f == 1'b0) begin
                            state <= S_RD_NEXT;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                S_RD_NEXT: begin
                    if (scl_fall) begin
                        sda_o <= rdata[7];
                        tx    <= {rdata[6:0], 1'b0};
                        cnt   <= 4'd1;
                        state <= S_RD_BYTE;
                    end
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
