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
    // A level change is accepted only after it persists for 5 clk samples,
    // so pulses of 4 clk cycles or fewer are ignored.
    // ------------------------------------------------------------------
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_f, sda_f;
    logic scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            scl_p <= scl_f;
            sda_p <= sda_f;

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
        end
    end

    // ------------------------------------------------------------------
    // Bus events (from filtered signals)
    // ------------------------------------------------------------------
    logic scl_rise, scl_fall, start_ev, stop_ev;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_ev = scl_p & scl_f & sda_p & ~sda_f;
    assign stop_ev  = scl_p & scl_f & ~sda_p & sda_f;

    // ------------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------------
    typedef enum logic [3:0] {
        IDLE,      // ignoring bus until START
        ADDR,      // receiving address byte
        AD_ACKD,   // address matched: wait for falling edge to drive ACK
        AD_ACKW,   // ACK driven: wait for falling edge to release
        WRX,       // receiving write-transfer byte
        WACKD,     // wait for falling edge to drive ACK
        WACKW,     // ACK driven: wait for falling edge to release
        RTX,       // transmitting read byte
        RACK       // waiting for master ACK/NACK
    } state_t;

    state_t state;

    logic [2:0] cnt;
    logic [7:0] sh;
    logic [7:0] nsh;
    logic       rw_r;
    logic       first;
    logic [7:0] ptr;
    logic [7:0] tx;
    logic       m_ack;

    logic [7:0] r0, r1, r2, r3;
    logic [7:0] rdv;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    assign nsh = {sh[6:0], sda_f};

    always_comb begin
        case (ptr)
            8'd0:    rdv = r0;
            8'd1:    rdv = r1;
            8'd2:    rdv = r2;
            8'd3:    rdv = r3;
            8'd4:    rdv = reg4_i;
            8'd5:    rdv = reg5_i;
            8'd6:    rdv = reg6_i;
            8'd7:    rdv = reg7_i;
            default: rdv = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            sda_o <= 1'b1;
            cnt   <= 3'd0;
            sh    <= 8'd0;
            rw_r  <= 1'b0;
            first <= 1'b0;
            ptr   <= 8'd0;
            tx    <= 8'd0;
            m_ack <= 1'b0;
            r0    <= 8'd0;
            r1    <= 8'd0;
            r2    <= 8'd0;
            r3    <= 8'd0;
        end else if (start_ev) begin
            state <= ADDR;
            cnt   <= 3'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            state <= IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                IDLE: begin
                    // nothing: ignore bus until next START
                end

                ADDR: begin
                    if (scl_rise) begin
                        sh <= nsh;
                        if (cnt == 3'd7) begin
                            cnt <= 3'd0;
                            if (nsh[7:1] == 7'h3C) begin
                                rw_r  <= sda_f;
                                state <= AD_ACKD;
                            end else begin
                                state <= IDLE;
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                AD_ACKD: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= AD_ACKW;
                    end
                end

                AD_ACKW: begin
                    if (scl_fall) begin
                        if (rw_r) begin
                            // read transfer: send register selected by pointer
                            tx    <= {rdv[6:0], 1'b0};
                            sda_o <= rdv[7];
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd0;
                            state <= RTX;
                        end else begin
                            // write transfer: next byte is pointer or data
                            sda_o <= 1'b1;
                            first <= 1'b1;
                            cnt   <= 3'd0;
                            state <= WRX;
                        end
                    end
                end

                WRX: begin
                    if (scl_rise) begin
                        sh <= nsh;
                        if (cnt == 3'd7) begin
                            cnt   <= 3'd0;
                            state <= WACKD;
                            if (first) begin
                                ptr   <= nsh;
                                first <= 1'b0;
                            end else begin
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: r0 <= nsh;
                                        2'd1: r1 <= nsh;
                                        2'd2: r2 <= nsh;
                                        default: r3 <= nsh;
                                    endcase
                                end
                                ptr <= ptr + 8'd1;
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                WACKD: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= WACKW;
                    end
                end

                WACKW: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        cnt   <= 3'd0;
                        state <= WRX;
                    end
                end

                RTX: begin
                    if (scl_fall) begin
                        if (cnt == 3'd7) begin
                            sda_o <= 1'b1;
                            state <= RACK;
                        end else begin
                            sda_o <= tx[7];
                            tx    <= {tx[6:0], 1'b0};
                            cnt   <= cnt + 3'd1;
                        end
                    end
                end

                RACK: begin
                    if (scl_rise) begin
                        m_ack <= ~sda_f;
                    end
                    if (scl_fall) begin
                        if (m_ack) begin
                            tx    <= {rdv[6:0], 1'b0};
                            sda_o <= rdv[7];
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd0;
                            state <= RTX;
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

endmodule
