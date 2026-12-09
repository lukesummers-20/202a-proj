module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic in,
    output logic out
);
    logic       s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            out <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= in;
            s2 <= s1;
            if (s2 == out) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                out <= s2;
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
        P_IDLE = 3'd0,  // not addressed, waiting for START
        P_RX   = 3'd1,  // receiving 8 bits from master
        P_RXW  = 3'd2,  // bit 8 done, waiting for falling edge to drive ACK
        P_9    = 3'd3,  // 9th clock pulse
        P_TX   = 3'd4   // sending 8 bits to master
    } phase_t;

    phase_t     phase;
    logic [2:0] cnt;
    logic [7:0] sh;
    logic [7:0] ptr;
    logic       is_addr;
    logic       rd;
    logic       got_ptr;
    logic       tx_started;
    logic       masterack;

    logic scl_f, sda_f;
    logic scl_q, sda_q;
    logic srise, sfall, start_ev, stop_ev;
    logic [7:0] rx_byte;
    logic [7:0] nv;

    i2c_filt u_scl (.clk(clk), .rst(rst), .in(scl),   .out(scl_f));
    i2c_filt u_sda (.clk(clk), .rst(rst), .in(sda_i), .out(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_q <= 1'b1;
            sda_q <= 1'b1;
        end else begin
            scl_q <= scl_f;
            sda_q <= sda_f;
        end
    end

    always_comb begin
        srise    = scl_f & ~scl_q;
        sfall    = ~scl_f & scl_q;
        start_ev = ~sda_f & sda_q & scl_f;
        stop_ev  = sda_f & ~sda_q & scl_f;
        rx_byte  = {sh[6:0], sda_f};
    end

    function automatic logic [7:0] rdval (
        input logic [7:0] p,
        input logic [7:0] r0, r1, r2, r3, r4, r5, r6, r7
    );
        case (p)
            8'd0:    rdval = r0;
            8'd1:    rdval = r1;
            8'd2:    rdval = r2;
            8'd3:    rdval = r3;
            8'd4:    rdval = r4;
            8'd5:    rdval = r5;
            8'd6:    rdval = r6;
            8'd7:    rdval = r7;
            default: rdval = 8'h00;
        endcase
    endfunction

    always_comb begin
        nv = rdval(ptr + 8'd1, reg0_o, reg1_o, reg2_o, reg3_o,
                   reg4_i, reg5_i, reg6_i, reg7_i);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            phase      <= P_IDLE;
            cnt        <= 3'd0;
            sh         <= 8'h00;
            ptr        <= 8'h00;
            is_addr    <= 1'b0;
            rd         <= 1'b0;
            got_ptr    <= 1'b0;
            tx_started <= 1'b0;
            masterack  <= 1'b1;
            sda_o      <= 1'b1;
            reg0_o     <= 8'h00;
            reg1_o     <= 8'h00;
            reg2_o     <= 8'h00;
            reg3_o     <= 8'h00;
        end else if (start_ev) begin
            phase      <= P_RX;
            cnt        <= 3'd0;
            is_addr    <= 1'b1;
            tx_started <= 1'b0;
            sda_o      <= 1'b1;
        end else if (stop_ev) begin
            phase <= P_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (phase)
                P_IDLE: begin
                    sda_o <= 1'b1;
                end

                P_RX: begin
                    if (srise) begin
                        if (cnt == 3'd7) begin
                            cnt <= 3'd0;
                            if (is_addr) begin
                                if (sh[6:0] == 7'h3C) begin
                                    rd         <= sda_f;
                                    is_addr    <= 1'b0;
                                    got_ptr    <= 1'b0;
                                    tx_started <= 1'b0;
                                    phase      <= P_RXW;
                                end else begin
                                    is_addr <= 1'b0;
                                    phase   <= P_IDLE;
                                end
                            end else begin
                                phase <= P_RXW;
                                if (!got_ptr) begin
                                    ptr     <= rx_byte;
                                    got_ptr <= 1'b1;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= rx_byte;
                                        8'd1: reg1_o <= rx_byte;
                                        8'd2: reg2_o <= rx_byte;
                                        8'd3: reg3_o <= rx_byte;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end else begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                P_RXW: begin
                    if (sfall) begin
                        sda_o <= 1'b0;   // acknowledge
                        phase <= P_9;
                    end
                end

                P_9: begin
                    if (srise) begin
                        masterack <= sda_f;
                    end
                    if (sfall) begin
                        if (!rd) begin
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            phase <= P_RX;
                        end else if (!tx_started) begin
                            tx_started <= 1'b1;
                            sh         <= nv_first(ptr, reg0_o, reg1_o, reg2_o, reg3_o,
                                                   reg4_i, reg5_i, reg6_i, reg7_i);
                            sda_o      <= nv_first(ptr, reg0_o, reg1_o, reg2_o, reg3_o,
                                                   reg4_i, reg5_i, reg6_i, reg7_i) [7];
                            cnt        <= 3'd0;
                            phase      <= P_TX;
                        end else begin
                            ptr <= ptr + 8'd1;
                            if (masterack) begin
                                sda_o <= 1'b1;
                                phase <= P_IDLE;
                            end else begin
                                sh    <= nv;
                                sda_o <= nv[7];
                                cnt   <= 3'd0;
                                phase <= P_TX;
                            end
                        end
                    end
                end

                P_TX: begin
                    if (sfall) begin
                        if (cnt == 3'd7) begin
                            sda_o <= 1'b1;   // release for the 9th pulse
                            cnt   <= 3'd0;
                            phase <= P_9;
                        end else begin
                            sda_o <= sh[6];
                            sh    <= {sh[6:0], 1'b0};
                            cnt   <= cnt + 3'd1;
                        end
                    end
                end

                default: phase <= P_IDLE;
            endcase
        end
    end

    // Value of the register selected by the pointer (used when a read starts).
    function automatic logic [7:0] nv_first (
        input logic [7:0] p,
        input logic [7:0] r0, r1, r2, r3, r4, r5, r6, r7
    );
        nv_first = rdval(p, r0, r1, r2, r3, r4, r5, r6, r7);
    endfunction

endmodule
