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
        S_IDLE,
        S_RX,
        S_ACKLO,
        S_ACKHI,
        S_ACKEND,
        S_TX,
        S_MACK,
        S_MACKEND
    } st_t;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_p, sda_p;

    // events
    logic scl_rise, scl_fall, start_ev, stop_ev;

    // FSM data
    st_t        state;
    logic [2:0] cnt;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic       is_addr;
    logic       addressed;
    logic       rw;
    logic       first;
    logic       ackval;

    logic [7:0] byte_now;
    logic       match;
    logic [7:0] rdata;

    assign byte_now = {shreg[6:0], sda_f};
    assign match    = (byte_now[7:1] == 7'h3C);

    // read data selected by pointer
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

    // synchronizers, glitch filter (pulses of 4 clk cycles or fewer are ignored)
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;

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

    // edge / condition detection on filtered signals
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = sda_p & ~sda_f & scl_f;
        stop_ev  = ~sda_p & sda_f & scl_f;
    end

    // protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            sda_o     <= 1'b1;
            ptr       <= 8'd0;
            reg0_o    <= 8'd0;
            reg1_o    <= 8'd0;
            reg2_o    <= 8'd0;
            reg3_o    <= 8'd0;
            cnt       <= 3'd0;
            shreg     <= 8'd0;
            txsh      <= 8'd0;
            is_addr   <= 1'b0;
            addressed <= 1'b0;
            rw        <= 1'b0;
            first     <= 1'b0;
            ackval    <= 1'b0;
        end else if (start_ev) begin
            state     <= S_RX;
            cnt       <= 3'd0;
            is_addr   <= 1'b1;
            addressed <= 1'b0;
            sda_o     <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until the next START
                end

                S_RX: begin
                    if (scl_rise) begin
                        shreg <= byte_now;
                        if (cnt == 3'd7) begin
                            cnt   <= 3'd0;
                            state <= S_ACKLO;
                            if (is_addr) begin
                                addressed <= match;
                                rw        <= byte_now[0];
                                first     <= match;
                                ackval    <= ~match;
                            end else begin
                                ackval <= 1'b0;
                                if (first) begin
                                    ptr   <= byte_now;
                                    first <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0: reg0_o <= byte_now;
                                        8'd1: reg1_o <= byte_now;
                                        8'd2: reg2_o <= byte_now;
                                        8'd3: reg3_o <= byte_now;
                                        default: ;
                                    endcase
                                end
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                S_ACKLO: begin
                    if (scl_fall) begin
                        sda_o <= ackval;
                        state <= S_ACKHI;
                    end
                end

                S_ACKHI: begin
                    if (scl_rise) begin
                        state <= S_ACKEND;
                    end
                end

                S_ACKEND: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        if (is_addr) begin
                            is_addr <= 1'b0;
                            if (addressed && rw) begin
                                sda_o <= rdata[7];
                                txsh  <= {rdata[6:0], 1'b0};
                                cnt   <= 3'd1;
                                state <= S_TX;
                            end else if (addressed) begin
                                cnt   <= 3'd0;
                                state <= S_RX;
                            end else begin
                                state <= S_IDLE;
                            end
                        end else begin
                            cnt   <= 3'd0;
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (cnt == 3'd0 || cnt == 3'd8) begin
                            // cnt==8: all 8 bits sent, release for the master ACK pulse
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            state <= S_MACK;
                        end else begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                            cnt   <= cnt + 3'd1;
                        end
                    end
                end

                S_MACK: begin
                    if (scl_rise) begin
                        ptr <= ptr + 8'd1;
                        if (sda_f == 1'b0) begin
                            state <= S_MACKEND;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                S_MACKEND: begin
                    if (scl_fall) begin
                        sda_o <= rdata[7];
                        txsh  <= {rdata[6:0], 1'b0};
                        cnt   <= 3'd1;
                        state <= S_TX;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
