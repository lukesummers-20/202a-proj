module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       sync1;
    logic       sync2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            sync1 <= 1'b1;
            sync2 <= 1'b1;
            cnt   <= 3'd0;
            q     <= 1'b1;
        end else begin
            sync1 <= d;
            sync2 <= sync1;
            if (sync2 != q) begin
                if (cnt == 3'd4) begin
                    q   <= sync2;
                    cnt <= 3'd0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= 3'd0;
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
    typedef enum logic [0:0] {S_IDLE = 1'b0, S_BYTE = 1'b1} state_t;

    state_t state;

    // Filtered bus signals
    logic sclf;
    logic sdaf;

    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .d(scl),   .q(sclf));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .d(sda_i), .q(sdaf));

    // Previous filtered values for edge detection
    logic sclp;
    logic sdap;

    always_ff @(posedge clk) begin
        if (rst) begin
            sclp <= 1'b1;
            sdap <= 1'b1;
        end else begin
            sclp <= sclf;
            sdap <= sdaf;
        end
    end

    logic scl_rise;
    logic scl_fall;
    logic start_ev;
    logic stop_ev;

    always_comb begin
        scl_rise = sclf & ~sclp;
        scl_fall = ~sclf & sclp;
        start_ev = sdap & ~sdaf & sclf;
        stop_ev  = ~sdap & sdaf & sclf;
    end

    // Protocol state
    logic [3:0] bcnt;      // number of scl pulses completed in current byte (0..9)
    logic [7:0] shreg;     // receive shift register
    logic [7:0] txsh;      // transmit shift register
    logic       ackm;      // master acknowledge value sampled during pulse 9
    logic [7:0] ptr;       // register pointer
    logic       rw;        // 1 = read transfer
    logic       ptr_first; // next data byte in write transfer is the pointer byte
    logic       addr_byte; // current byte is the address byte
    logic       tx_mode;   // current byte is being transmitted by this device

    logic [7:0] rxb;
    logic [7:0] rd_val;

    always_comb begin
        rxb = {shreg[6:0], sdaf};
    end

    always_comb begin
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            bcnt       <= 4'd0;
            shreg      <= 8'd0;
            txsh       <= 8'd0;
            ackm       <= 1'b0;
            ptr        <= 8'd0;
            rw         <= 1'b0;
            ptr_first  <= 1'b0;
            addr_byte  <= 1'b0;
            tx_mode    <= 1'b0;
            reg0_o     <= 8'd0;
            reg1_o     <= 8'd0;
            reg2_o     <= 8'd0;
            reg3_o     <= 8'd0;
        end else if (start_ev) begin
            state     <= S_BYTE;
            bcnt      <= 4'd0;
            addr_byte <= 1'b1;
            tx_mode   <= 1'b0;
            sda_o     <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else if (state == S_BYTE) begin
            if (scl_rise) begin
                if (bcnt < 4'd8) begin
                    if (!tx_mode) shreg <= rxb;
                    bcnt <= bcnt + 4'd1;
                end else begin
                    bcnt <= 4'd9;
                    if (tx_mode) ackm <= sdaf;
                end

                // Byte complete at the 8th rising edge (receive mode)
                if (bcnt == 4'd7 && !tx_mode) begin
                    if (addr_byte) begin
                        if (rxb[7:1] == 7'h3C) begin
                            rw        <= rxb[0];
                            ptr_first <= 1'b1;
                        end else begin
                            state <= S_IDLE;
                        end
                    end else begin
                        if (ptr_first) begin
                            ptr       <= rxb;
                            ptr_first <= 1'b0;
                        end else begin
                            case (ptr)
                                8'd0: reg0_o <= rxb;
                                8'd1: reg1_o <= rxb;
                                8'd2: reg2_o <= rxb;
                                8'd3: reg3_o <= rxb;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                    end
                end
            end

            if (scl_fall) begin
                if (tx_mode) begin
                    if (bcnt == 4'd8) begin
                        sda_o <= 1'b1;               // release after last bit
                    end else if (bcnt == 4'd9) begin
                        if (!ackm) begin             // master acknowledged: next byte
                            sda_o <= rd_val[7];
                            txsh  <= {rd_val[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            bcnt  <= 4'd0;
                        end else begin               // master NACK: stop sending
                            state   <= S_IDLE;
                            sda_o   <= 1'b1;
                            tx_mode <= 1'b0;
                        end
                    end else if (bcnt >= 4'd1 && bcnt <= 4'd7) begin
                        sda_o <= txsh[7];
                        txsh  <= {txsh[6:0], 1'b0};
                    end
                end else begin
                    if (bcnt == 4'd8) begin
                        sda_o <= 1'b0;               // acknowledge
                    end else if (bcnt == 4'd9) begin
                        sda_o <= 1'b1;               // release ack
                        bcnt  <= 4'd0;
                        if (addr_byte) begin
                            addr_byte <= 1'b0;
                            if (rw) begin
                                tx_mode <= 1'b1;
                                sda_o   <= rd_val[7];
                                txsh    <= {rd_val[6:0], 1'b0};
                                ptr     <= ptr + 8'd1;
                            end
                        end
                    end
                end
            end
        end
    end

endmodule
