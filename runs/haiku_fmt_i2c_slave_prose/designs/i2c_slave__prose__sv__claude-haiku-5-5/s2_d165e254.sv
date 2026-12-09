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
    // A level change is accepted only after 5 consecutive identical
    // samples, so pulses of 4 clk cycles or fewer are ignored.
    // ------------------------------------------------------------------
    logic       scl_s1, scl_s2, sda_s1, sda_s2;
    logic [4:0] scl_h, sda_h;
    logic       scl_f, sda_f, scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1;
            scl_s2 <= 1'b1;
            sda_s1 <= 1'b1;
            sda_s2 <= 1'b1;
            scl_h  <= 5'h1F;
            sda_h  <= 5'h1F;
            scl_f  <= 1'b1;
            sda_f  <= 1'b1;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_h  <= {scl_h[3:0], scl_s2};
            sda_h  <= {sda_h[3:0], sda_s2};
            if (scl_h == 5'h1F)
                scl_f <= 1'b1;
            else if (scl_h == 5'h00)
                scl_f <= 1'b0;
            if (sda_h == 5'h1F)
                sda_f <= 1'b1;
            else if (sda_h == 5'h00)
                sda_f <= 1'b0;
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    // ------------------------------------------------------------------
    // Event detection
    // ------------------------------------------------------------------
    logic scl_rise, scl_fall, start_ev, stop_ev;

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = sda_p & ~sda_f & scl_f;
        stop_ev  = ~sda_p & sda_f & scl_f;
    end

    // ------------------------------------------------------------------
    // Protocol state machine
    // ------------------------------------------------------------------
    typedef enum logic [3:0] {
        IDLE,     // not addressed, ignore bus until START
        ADDR,     // receiving address byte
        A_DRV,    // drive acknowledge (low) at next SCL low phase
        A_WAIT,   // wait for end of acknowledge bit
        WR_RX,    // receiving write data byte
        RD_PRE,   // load first bit of read byte at next SCL low
        SEND,     // sending read data bits
        R_ACK     // waiting for master acknowledge of read byte
    } state_t;

    state_t     state;
    logic [3:0] cnt;
    logic [7:0] sh;
    logic       rw;
    logic       have_ptr;
    logic [7:0] ptr;
    logic [7:0] rd_val;
    logic [7:0] byte_c;

    always_comb begin
        byte_c = {sh[6:0], sda_f};
    end

    always_comb begin
        if (ptr[7:3] != 5'd0) begin
            rd_val = 8'h00;
        end else begin
            case (ptr[2:0])
                3'd0: rd_val = reg0_o;
                3'd1: rd_val = reg1_o;
                3'd2: rd_val = reg2_o;
                3'd3: rd_val = reg3_o;
                3'd4: rd_val = reg4_i;
                3'd5: rd_val = reg5_i;
                3'd6: rd_val = reg6_i;
                default: rd_val = reg7_i;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= IDLE;
            sda_o    <= 1'b1;
            cnt      <= 4'd0;
            sh       <= 8'h00;
            rw       <= 1'b0;
            have_ptr <= 1'b0;
            ptr      <= 8'h00;
            reg0_o   <= 8'h00;
            reg1_o   <= 8'h00;
            reg2_o   <= 8'h00;
            reg3_o   <= 8'h00;
        end else begin
            if (start_ev) begin
                state    <= ADDR;
                cnt      <= 4'd0;
                sda_o    <= 1'b1;
                have_ptr <= 1'b0;
            end else if (stop_ev) begin
                state <= IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    IDLE: begin
                        // ignore everything until next START
                    end

                    ADDR: begin
                        if (scl_rise) begin
                            sh  <= byte_c;
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd7) begin
                                if (byte_c[7:1] == 7'h3C) begin
                                    rw    <= byte_c[0];
                                    state <= A_DRV;
                                end else begin
                                    state <= IDLE;
                                end
                            end
                        end
                    end

                    A_DRV: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= A_WAIT;
                        end
                    end

                    A_WAIT: begin
                        if (scl_fall) begin
                            if (rw) begin
                                sda_o <= rd_val[7];
                                sh    <= {rd_val[6:0], 1'b0};
                                cnt   <= 4'd1;
                                state <= SEND;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= WR_RX;
                            end
                        end
                    end

                    WR_RX: begin
                        if (scl_rise) begin
                            sh  <= byte_c;
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd7) begin
                                state <= A_DRV;
                                if (!have_ptr) begin
                                    ptr      <= byte_c;
                                    have_ptr <= 1'b1;
                                end else begin
                                    if (ptr[7:2] == 6'd0) begin
                                        case (ptr[1:0])
                                            2'd0: reg0_o <= byte_c;
                                            2'd1: reg1_o <= byte_c;
                                            2'd2: reg2_o <= byte_c;
                                            default: reg3_o <= byte_c;
                                        endcase
                                    end
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end

                    RD_PRE: begin
                        if (scl_fall) begin
                            sda_o <= rd_val[7];
                            sh    <= {rd_val[6:0], 1'b0};
                            cnt   <= 4'd1;
                            state <= SEND;
                        end
                    end

                    SEND: begin
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= R_ACK;
                            end else begin
                                sda_o <= sh[7];
                                sh    <= {sh[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end

                    R_ACK: begin
                        if (scl_rise) begin
                            ptr <= ptr + 8'd1;
                            if (!sda_f)
                                state <= RD_PRE;
                            else
                                state <= IDLE;
                        end
                    end

                    default: state <= IDLE;
                endcase
            end
        end
    end

endmodule
