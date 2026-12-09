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
        ST_RX,
        ST_RXACKP,
        ST_RXACKW,
        ST_TX,
        ST_TXACKM
    } state_t;

    state_t state;

    // ---------------- Glitch filters ----------------
    // A new level must persist for 5 consecutive clk samples to be accepted,
    // so pulses of 4 clk cycles or fewer are ignored.
    logic       scl_s, sda_s;
    logic [2:0] scl_c, sda_c;
    logic       scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s <= 1'b1;
            sda_s <= 1'b1;
            scl_c <= 3'd0;
            sda_c <= 3'd0;
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            if (scl != scl_s) begin
                if (scl_c == 3'd4) begin
                    scl_s <= scl;
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end

            if (sda_i != sda_s) begin
                if (sda_c == 3'd4) begin
                    sda_s <= sda_i;
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end

            scl_p <= scl_s;
            sda_p <= sda_s;
        end
    end

    // ---------------- Event detection ----------------
    logic scl_rise, scl_fall, start, stop;

    always_comb begin
        scl_rise = scl_s & ~scl_p;
        scl_fall = ~scl_s & scl_p;
        start    = ~sda_s & sda_p & scl_s;
        stop     = sda_s & ~sda_p & scl_s;
    end

    // ---------------- Registers and control ----------------
    logic [7:0] ptr;
    logic [7:0] r0, r1, r2, r3;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [2:0] bitcnt;
    logic       in_addr;
    logic       rd_dir;
    logic       first;
    logic [7:0] rdv;

    // Read value of the register selected by the pointer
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

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= ST_IDLE;
            sda_o   <= 1'b1;
            in_addr <= 1'b0;
            rd_dir  <= 1'b0;
            first   <= 1'b0;
            bitcnt  <= 3'd0;
            shreg   <= 8'd0;
            txsh    <= 8'd0;
            ptr     <= 8'd0;
            r0      <= 8'd0;
            r1      <= 8'd0;
            r2      <= 8'd0;
            r3      <= 8'd0;
        end else if (start) begin
            state   <= ST_RX;
            in_addr <= 1'b1;
            rd_dir  <= 1'b0;
            first   <= 1'b0;
            bitcnt  <= 3'd0;
            sda_o   <= 1'b1;
        end else if (stop) begin
            state <= ST_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                ST_IDLE: begin
                    sda_o <= 1'b1;
                end

                ST_RX: begin
                    if (scl_rise) begin
                        shreg  <= {shreg[6:0], sda_s};
                        bitcnt <= bitcnt + 3'd1;
                        if (bitcnt == 3'd7) begin
                            state <= ST_RXACKP;
                        end
                    end
                end

                ST_RXACKP: begin
                    if (scl_fall) begin
                        if (in_addr) begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o   <= 1'b0;
                                in_addr <= 1'b0;
                                rd_dir  <= shreg[0];
                                first   <= ~shreg[0];
                                state   <= ST_RXACKW;
                            end else begin
                                sda_o <= 1'b1;
                                state <= ST_IDLE;
                            end
                        end else begin
                            // data byte of a write transfer
                            sda_o <= 1'b0;
                            state <= ST_RXACKW;
                            if (first) begin
                                ptr   <= shreg;
                                first <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: r0 <= shreg;
                                    8'd1: r1 <= shreg;
                                    8'd2: r2 <= shreg;
                                    8'd3: r3 <= shreg;
                                    default: ;
                                endcase
                            end
                        end
                    end
                end

                ST_RXACKW: begin
                    if (scl_fall) begin
                        if (rd_dir) begin
                            // read transfer: start sending the selected register
                            sda_o  <= rdv[7];
                            txsh   <= {rdv[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            state  <= ST_TX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 3'd0;
                            state  <= ST_RX;
                        end
                    end
                end

                ST_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 3'd7) begin
                            sda_o <= 1'b1;
                            state <= ST_TXACKM;
                        end else begin
                            sda_o  <= txsh[7];
                            txsh   <= {txsh[6:0], 1'b0};
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                ST_TXACKM: begin
                    if (scl_fall) begin
                        if (!sda_s) begin
                            // master acknowledged: send next byte
                            sda_o  <= rdv[7];
                            txsh   <= {rdv[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            state  <= ST_TX;
                        end else begin
                            // master did not acknowledge: stop sending
                            sda_o <= 1'b1;
                            state <= ST_IDLE;
                        end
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
