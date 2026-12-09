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

    // ------------------------------------------------------------------
    // Input synchronizers and glitch filters
    // A level change is accepted only after the new level has been seen
    // for 5 consecutive clk cycles, so pulses of 4 cycles or fewer are
    // ignored.
    // ------------------------------------------------------------------
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f;
    logic [2:0] scl_c, sda_c;
    logic scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1;
            scl_s2 <= 1'b1;
            sda_s1 <= 1'b1;
            sda_s2 <= 1'b1;
            scl_f  <= 1'b1;
            sda_f  <= 1'b1;
            scl_c  <= 3'd0;
            sda_c  <= 3'd0;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;

            if (scl_s2 != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_s2;
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end

            if (sda_s2 != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_s2;
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end
        end
    end

    // ------------------------------------------------------------------
    // Edge and condition events (single clk cycle pulses)
    // ------------------------------------------------------------------
    logic scl_fall, scl_rise, sda_fall, sda_rise, start_ev, stop_ev;

    always_comb begin
        scl_fall = scl_p & ~scl_f;
        scl_rise = ~scl_p & scl_f;
        sda_fall = sda_p & ~sda_f;
        sda_rise = ~sda_p & sda_f;
        start_ev = sda_fall & scl_f;
        stop_ev  = sda_rise & scl_f;
    end

    // ------------------------------------------------------------------
    // Registers and pointer
    // ------------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,   // waiting for START
        S_RX,     // receiving a byte from the master
        S_ASET,   // drive ACK low on next falling edge (or NACK by ignoring)
        S_AHOLD,  // ACK held, wait for rising edge
        S_AREL,   // release after ACK, start read data if read transfer
        S_SEND,   // sending a data byte to the master
        S_SREL,   // release after last data bit
        S_SACK,   // sample master's ACK/NACK
        S_IGN     // ignore bus until next START
    } state_t;

    state_t state;
    logic [2:0] bcnt;
    logic [7:0] shift;
    logic [7:0] tx;
    logic       in_addr;
    logic       rw_q;
    logic       ptr_phase;
    logic [7:0] ptr;
    logic [7:0] rdat;
    logic [7:0] byte_in;
    logic       addr_match;

    always_comb begin
        byte_in    = {shift[6:0], sda_f};
        addr_match = (shift[7:1] == 7'h3C);
    end

    always_comb begin
        case (ptr)
            8'd0:    rdat = reg0_o;
            8'd1:    rdat = reg1_o;
            8'd2:    rdat = reg2_o;
            8'd3:    rdat = reg3_o;
            8'd4:    rdat = reg4_i;
            8'd5:    rdat = reg5_i;
            8'd6:    rdat = reg6_i;
            8'd7:    rdat = reg7_i;
            default: rdat = 8'h00;
        endcase
    end

    // ------------------------------------------------------------------
    // Protocol state machine
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            sda_o     <= 1'b1;
            bcnt      <= 3'd0;
            shift     <= 8'd0;
            tx        <= 8'd0;
            in_addr   <= 1'b0;
            rw_q      <= 1'b0;
            ptr_phase <= 1'b0;
            ptr       <= 8'd0;
            reg0_o    <= 8'd0;
            reg1_o    <= 8'd0;
            reg2_o    <= 8'd0;
            reg3_o    <= 8'd0;
        end else if (start_ev) begin
            state   <= S_RX;
            bcnt    <= 3'd0;
            in_addr <= 1'b1;
            sda_o   <= 1'b1;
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
                        shift <= byte_in;
                        if (bcnt == 3'd7) begin
                            bcnt  <= 3'd0;
                            state <= S_ASET;
                            if (in_addr) begin
                                rw_q      <= sda_f;
                                ptr_phase <= 1'b1;
                            end else begin
                                if (ptr_phase) begin
                                    ptr       <= byte_in;
                                    ptr_phase <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    if (ptr < 8'd4) begin
                                        case (ptr[1:0])
                                            2'd0: reg0_o <= byte_in;
                                            2'd1: reg1_o <= byte_in;
                                            2'd2: reg2_o <= byte_in;
                                            default: reg3_o <= byte_in;
                                        endcase
                                    end
                                end
                            end
                        end else begin
                            bcnt <= bcnt + 3'd1;
                        end
                    end
                end

                S_ASET: begin
                    if (scl_fall) begin
                        if (in_addr && !addr_match) begin
                            state <= S_IGN;
                            sda_o <= 1'b1;
                        end else begin
                            sda_o <= 1'b0;
                            state <= S_AHOLD;
                        end
                    end
                end

                S_AHOLD: begin
                    if (scl_rise) begin
                        state <= S_AREL;
                    end
                end

                S_AREL: begin
                    if (scl_fall) begin
                        in_addr <= 1'b0;
                        bcnt    <= 3'd0;
                        if (rw_q) begin
                            sda_o <= rdat[7];
                            tx    <= {rdat[6:0], 1'b0};
                            state <= S_SEND;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RX;
                        end
                    end
                end

                S_SEND: begin
                    if (scl_fall) begin
                        sda_o <= tx[7];
                        tx    <= tx << 1;
                    end else if (scl_rise) begin
                        if (bcnt == 3'd7) begin
                            bcnt  <= 3'd0;
                            ptr   <= ptr + 8'd1;
                            state <= S_SREL;
                        end else begin
                            bcnt <= bcnt + 3'd1;
                        end
                    end
                end

                S_SREL: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= S_SACK;
                    end
                end

                S_SACK: begin
                    if (scl_rise) begin
                        if (sda_f == 1'b0) begin
                            state <= S_AREL;
                        end else begin
                            state <= S_IGN;
                        end
                    end
                end

                S_IGN: begin
                    sda_o <= 1'b1;
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
