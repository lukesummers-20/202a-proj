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
        ST_IDLE,
        ST_ADDR,
        ST_ACK,
        ST_RX,
        ST_TX,
        ST_TXACK
    } state_t;

    state_t      state;
    logic [3:0]  cnt;
    logic [7:0]  shreg;
    logic [7:0]  txbyte;
    logic [7:0]  ptr;
    logic        rdmode;
    logic        first;

    // synchronizers
    logic scl_s1, scl_s2;
    logic sda_s1, sda_s2;

    // glitch-filtered signals
    logic scl_f, sda_f;
    logic scl_d, sda_d;
    logic [2:0] scl_cnt, sda_cnt;

    logic scl_rise, scl_fall, start, stop;
    logic [7:0] rdval;

    // synchronize inputs
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1;
            scl_s2 <= 1'b1;
            sda_s1 <= 1'b1;
            sda_s2 <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
        end
    end

    // glitch filter: a level change is accepted only after 5 consecutive
    // clk samples that differ from the filtered value
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_d   <= 1'b1;
            sda_d   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;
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

    // event detection on filtered signals
    always_comb begin
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start    = ~sda_f & sda_d & scl_f;
        stop     = sda_f & ~sda_d & scl_f;
    end

    // read multiplexer
    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    // protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= ST_IDLE;
            cnt    <= 4'd0;
            shreg  <= 8'd0;
            txbyte <= 8'd0;
            ptr    <= 8'd0;
            rdmode <= 1'b0;
            first  <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start) begin
            state <= ST_ADDR;
            cnt   <= 4'd0;
            sda_o <= 1'b1;
        end else if (stop) begin
            state <= ST_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                ST_IDLE: begin
                    sda_o <= 1'b1;
                end

                ST_ADDR: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end else if (scl_fall && cnt == 4'd8) begin
                        cnt    <= 4'd0;
                        rdmode <= shreg[0];
                        first  <= 1'b1;
                        if (shreg[7:1] == 7'h3C) begin
                            sda_o <= 1'b0;
                            state <= ST_ACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= ST_IDLE;
                        end
                    end
                end

                ST_ACK: begin
                    if (scl_fall) begin
                        cnt   <= 4'd0;
                        sda_o <= 1'b1;
                        if (rdmode) begin
                            state  <= ST_TX;
                            txbyte <= rdval;
                            ptr    <= ptr + 8'd1;
                            sda_o  <= rdval[7];
                        end else begin
                            state <= ST_RX;
                        end
                    end
                end

                ST_RX: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end else if (scl_fall && cnt == 4'd8) begin
                        cnt   <= 4'd0;
                        sda_o <= 1'b0;
                        state <= ST_ACK;
                        if (first) begin
                            ptr   <= shreg;
                            first <= 1'b0;
                        end else begin
                            ptr <= ptr + 8'd1;
                            if (ptr[7:2] == 6'd0) begin
                                case (ptr[1:0])
                                    2'd0: reg0_o <= shreg;
                                    2'd1: reg1_o <= shreg;
                                    2'd2: reg2_o <= shreg;
                                    default: reg3_o <= shreg;
                                endcase
                            end
                        end
                    end
                end

                ST_TX: begin
                    if (scl_rise) begin
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            cnt   <= 4'd0;
                            sda_o <= 1'b1;
                            state <= ST_TXACK;
                        end else begin
                            sda_o <= txbyte[3'd7 - cnt[2:0]];
                        end
                    end
                end

                ST_TXACK: begin
                    if (scl_rise) begin
                        if (sda_f) begin
                            // master did not acknowledge: end of read
                            state <= ST_IDLE;
                        end
                    end else if (scl_fall) begin
                        cnt    <= 4'd0;
                        state  <= ST_TX;
                        txbyte <= rdval;
                        ptr    <= ptr + 8'd1;
                        sda_o  <= rdval[7];
                    end
                end

                default: begin
                    state <= ST_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
