module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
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
        IDLE,     // ignore bus until START
        RX,       // receiving a byte (address or write data)
        ACKDRV,   // next falling edge: drive ACK
        ACKHOLD,  // next falling edge: release ACK
        TX,       // transmitting a byte
        TXACK,    // sample master's ACK/NACK on rising edge
        TXNEXT    // next falling edge: load next byte
    } state_t;

    state_t      state;
    logic [2:0]  bcnt;
    logic [7:0]  shreg;
    logic [7:0]  txsh;
    logic        addr_phase;
    logic        is_read;
    logic        ptr_set;
    logic [7:0]  ptr;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic scl_rise, scl_fall, start_ev, stop_ev;
    logic [7:0] rx_byte;
    logic [7:0] rdval;

    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_ev = sda_p & ~sda_f & scl_f;
    assign stop_ev  = ~sda_p & sda_f & scl_f;
    assign rx_byte  = {shreg[6:0], sda_f};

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

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= IDLE;
            sda_o      <= 1'b1;
            ptr        <= 8'd0;
            reg0_o     <= 8'd0;
            reg1_o     <= 8'd0;
            reg2_o     <= 8'd0;
            reg3_o     <= 8'd0;
            bcnt       <= 3'd0;
            shreg      <= 8'd0;
            txsh       <= 8'd0;
            addr_phase <= 1'b0;
            is_read    <= 1'b0;
            ptr_set    <= 1'b0;
        end else if (start_ev) begin
            state      <= RX;
            bcnt       <= 3'd0;
            addr_phase <= 1'b1;
            is_read    <= 1'b0;
            ptr_set    <= 1'b0;
            sda_o      <= 1'b1;
        end else if (stop_ev) begin
            state <= IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                IDLE: begin
                    // ignore everything until START
                end

                RX: begin
                    if (scl_rise) begin
                        shreg <= rx_byte;
                        if (bcnt == 3'd7) begin
                            bcnt <= 3'd0;
                            if (addr_phase) begin
                                if (rx_byte[7:1] == 7'h3C) begin
                                    addr_phase <= 1'b0;
                                    is_read    <= rx_byte[0];
                                    ptr_set    <= 1'b0;
                                    state      <= ACKDRV;
                                end else begin
                                    state <= IDLE;
                                end
                            end else begin
                                state <= ACKDRV;
                                if (!ptr_set) begin
                                    ptr     <= rx_byte;
                                    ptr_set <= 1'b1;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0: reg0_o <= rx_byte;
                                        8'd1: reg1_o <= rx_byte;
                                        8'd2: reg2_o <= rx_byte;
                                        8'd3: reg3_o <= rx_byte;
                                        default: ;
                                    endcase
                                end
                            end
                        end else begin
                            bcnt <= bcnt + 3'd1;
                        end
                    end
                end

                ACKDRV: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= ACKHOLD;
                    end
                end

                ACKHOLD: begin
                    if (scl_fall) begin
                        if (is_read) begin
                            sda_o <= rdval[7];
                            txsh  <= {rdval[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            bcnt  <= 3'd1;
                            state <= TX;
                        end else begin
                            sda_o <= 1'b1;
                            bcnt  <= 3'd0;
                            state <= RX;
                        end
                    end
                end

                TX: begin
                    if (scl_fall) begin
                        if (bcnt == 3'd0) begin
                            // all 8 bits driven; release for ACK pulse
                            sda_o <= 1'b1;
                            state <= TXACK;
                        end else begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                            bcnt  <= bcnt + 3'd1;
                        end
                    end
                end

                TXACK: begin
                    if (scl_rise) begin
                        if (sda_f) state <= IDLE;   // NACK: send nothing more
                        else       state <= TXNEXT; // ACK: send next byte
                    end
                end

                TXNEXT: begin
                    if (scl_fall) begin
                        sda_o <= rdval[7];
                        txsh  <= {rdval[6:0], 1'b0};
                        ptr   <= ptr + 8'd1;
                        bcnt  <= 3'd1;
                        state <= TX;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
