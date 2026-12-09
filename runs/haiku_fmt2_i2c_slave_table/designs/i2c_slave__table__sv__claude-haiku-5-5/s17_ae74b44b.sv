module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    // Two-flop synchronizer followed by a 5-sample debounce:
    // a level change is accepted only after it has persisted for 5 clk cycles,
    // so pulses of 4 clk cycles or fewer are ignored.
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            cnt <= 3'd0;
            q   <= 1'b1;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule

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
        IGN,        // ignoring bus until next START
        RX_ADDR,    // receiving address byte
        ACK_ADDR,   // driving address acknowledge
        RX_WFIRST,  // receiving pointer byte of write transfer
        RX_WDATA,   // receiving data byte of write transfer
        ACK_W,      // driving write-data acknowledge
        TX_BYTE,    // sending read data byte
        TX_ACK      // waiting for master acknowledge of read byte
    } phase_t;

    phase_t     phase;
    logic       scl_f;
    logic       sda_f;
    logic       scl_prev;
    logic       sda_prev;
    logic       ev_rise;
    logic       ev_fall;
    logic       ev_start;
    logic       ev_stop;
    logic [3:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] ptr;
    logic [7:0] rd_byte;
    logic       rd_q;
    logic       nak_q;

    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_prev <= scl_f;
            sda_prev <= sda_f;
        end
    end

    always_comb begin
        ev_rise  = scl_f & ~scl_prev;
        ev_fall  = ~scl_f & scl_prev;
        ev_start = ~sda_f & sda_prev & scl_f;
        ev_stop  =  sda_f & ~sda_prev & scl_f;
    end

    // Register read mux
    always_comb begin
        case (ptr)
            8'd0:    rd_byte = reg0_o;
            8'd1:    rd_byte = reg1_o;
            8'd2:    rd_byte = reg2_o;
            8'd3:    rd_byte = reg3_o;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            phase  <= IGN;
            sda_o  <= 1'b1;
            bitcnt <= 4'd0;
            shreg  <= 8'd0;
            ptr    <= 8'd0;
            rd_q   <= 1'b0;
            nak_q  <= 1'b0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (ev_start) begin
            phase  <= RX_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (ev_stop) begin
            phase  <= IGN;
            sda_o  <= 1'b1;
        end else begin
            if (phase == RX_ADDR || phase == RX_WFIRST || phase == RX_WDATA) begin
                if (ev_rise && bitcnt != 4'd8) begin
                    shreg  <= {shreg[6:0], sda_f};
                    bitcnt <= bitcnt + 4'd1;
                end else if (ev_fall && bitcnt == 4'd8) begin
                    bitcnt <= 4'd0;
                    if (phase == RX_ADDR) begin
                        if (shreg[7:1] == 7'h3C) begin
                            sda_o <= 1'b0;
                            rd_q  <= shreg[0];
                            phase <= ACK_ADDR;
                        end else begin
                            sda_o <= 1'b1;
                            phase <= IGN;
                        end
                    end else if (phase == RX_WFIRST) begin
                        ptr   <= shreg;
                        sda_o <= 1'b0;
                        phase <= ACK_W;
                    end else begin
                        if (ptr < 8'd4) begin
                            case (ptr[1:0])
                                2'd0: reg0_o <= shreg;
                                2'd1: reg1_o <= shreg;
                                2'd2: reg2_o <= shreg;
                                default: reg3_o <= shreg;
                            endcase
                        end
                        ptr   <= ptr + 8'd1;
                        sda_o <= 1'b0;
                        phase <= ACK_W;
                    end
                end
            end else if (phase == ACK_ADDR) begin
                if (ev_fall) begin
                    bitcnt <= 4'd0;
                    if (rd_q) begin
                        sda_o  <= rd_byte[7];
                        shreg  <= {rd_byte[6:0], 1'b0};
                        bitcnt <= 4'd1;
                        phase  <= TX_BYTE;
                    end else begin
                        sda_o <= 1'b1;
                        phase <= RX_WFIRST;
                    end
                end
            end else if (phase == ACK_W) begin
                if (ev_fall) begin
                    sda_o  <= 1'b1;
                    bitcnt <= 4'd0;
                    phase  <= RX_WDATA;
                end
            end else if (phase == TX_BYTE) begin
                if (ev_fall) begin
                    if (bitcnt != 4'd8) begin
                        sda_o  <= shreg[7];
                        shreg  <= {shreg[6:0], 1'b0};
                        bitcnt <= bitcnt + 4'd1;
                    end else begin
                        sda_o  <= 1'b1;
                        ptr    <= ptr + 8'd1;
                        bitcnt <= 4'd0;
                        phase  <= TX_ACK;
                    end
                end
            end else if (phase == TX_ACK) begin
                if (ev_rise) begin
                    nak_q <= sda_f;
                end else if (ev_fall) begin
                    if (!nak_q) begin
                        sda_o  <= rd_byte[7];
                        shreg  <= {rd_byte[6:0], 1'b0};
                        bitcnt <= 4'd1;
                        phase  <= TX_BYTE;
                    end else begin
                        sda_o <= 1'b1;
                        phase <= IGN;
                    end
                end
            end
            // IGN: nothing to do, sda_o stays released
        end
    end

endmodule
